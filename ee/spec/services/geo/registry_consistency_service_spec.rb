# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Geo::RegistryConsistencyService,
  :geo,
  :use_clean_rails_memory_store_caching,
  feature_category: :geo_replication do
  include EE::GeoHelpers

  let_it_be(:secondary) { create(:geo_node) }

  before do
    stub_current_geo_node(secondary)
    stub_registry_replication_config(enabled: true)
    stub_external_diffs_setting(enabled: true)
  end

  shared_examples 'registry consistency service' do |klass|
    let(:registry_class) { klass }
    let(:registry_class_factory) { registry_factory_name(registry_class) }
    let(:model_class) { registry_class.model_class }
    let(:model_class_factory) { model_class_factory_name(registry_class) }
    let(:model_foreign_key) { registry_class.model_foreign_key }
    let(:batch_size) { 2 }

    subject { described_class.new(registry_class, batch_size: batch_size) }

    describe 'registry_class interface' do
      it 'defines a model_class' do
        expect(registry_class.model_class).not_to be_nil
      end

      it 'responds to .name' do
        expect(registry_class).to respond_to(:name)
      end

      it 'responds to .insert_for_model_ids' do
        expect(registry_class).to respond_to(:insert_for_model_ids)
      end

      it 'responds to .delete_for_model_ids' do
        expect(registry_class).to respond_to(:delete_for_model_ids)
      end

      it 'responds to .find_registry_differences' do
        expect(registry_class).to respond_to(:find_registry_differences)
      end
    end

    describe '#execute' do
      context 'when there are replicable records missing registries' do
        let!(:expected_batch) { create_list(model_class_factory, batch_size) }

        it 'creates missing registries up to the batch size and returns truthy', :aggregate_failures do
          not_expected = create(model_class_factory) # rubocop:disable Rails/SaveBang
          result = nil

          expect { result = subject.execute }
            .to change { registry_class.model_id_in(expected_batch).count }.by(batch_size)
          expect(result).to be_truthy
          expect(registry_class.model_id_in(not_expected)).to be_none
        end
      end

      context 'when there are unused registries' do
        context 'with no replicable records' do
          let(:records) { create_list(model_class_factory, batch_size) }
          let(:unused_model_ids) { records.map(&:id) }

          let!(:registries) do
            records.map do |record|
              create(registry_class_factory, model_foreign_key => record.id)
            end
          end

          before do
            model_class.where(model_class.primary_key => unused_model_ids).delete_all
          end

          it 'deletes unused registries and returns truthy', :sidekiq_inline, :aggregate_failures do
            expect(subject.execute).to be_truthy
            expect(registry_class.where(model_foreign_key => unused_model_ids)).to be_empty
          end
        end

        context 'when the unused registry foreign key ids are lower than the first replicable model id' do
          let(:records) { create_list(model_class_factory, batch_size) }
          let(:unused_registry_ids) { [records.first].map(&:id) }

          let!(:registries) do
            records.map do |record|
              create(registry_class_factory, model_foreign_key => record.id)
            end
          end

          before do
            model_class.where(model_class.primary_key => unused_registry_ids).delete_all
          end

          it 'deletes unused registries and returns truthy', :sidekiq_inline, :aggregate_failures do
            expect(subject.execute).to be_truthy
            expect(registry_class.where(model_foreign_key => unused_registry_ids)).to be_empty
          end
        end

        context 'when the unused registry foreign key ids are greater than the last replicable model id' do
          let(:records) { create_list(model_class_factory, batch_size) }
          let(:unused_registry_ids) { [records.last].map(&:id) }

          let!(:registries) do
            records.map do |record|
              create(registry_class_factory, model_foreign_key => record.id)
            end
          end

          before do
            model_class.where(model_class.primary_key => unused_registry_ids).delete_all
          end

          it 'deletes unused registries and returns truthy', :sidekiq_inline, :aggregate_failures do
            # Executing two times because when the first source record's ID is 3 or greater, the
            # first execution processes a range which only skips over the gap of unused IDs.
            results = Array.new(2) { subject.execute }

            expect(results).to include(true)
            expect(registry_class.where(model_foreign_key => unused_registry_ids)).to be_empty
          end
        end
      end

      context 'when all replicable records have registries' do
        it 'does nothing and returns falsey', :aggregate_failures do
          create_list(model_class_factory, batch_size)

          subject.execute # create the missing registries
          result = nil

          expect { result = subject.execute }.not_to change { registry_class.count }
          expect(result).to be_falsey
        end
      end

      context 'when there are no replicable records' do
        it 'does nothing and returns falsey', :aggregate_failures do
          result = nil

          expect { result = subject.execute }.not_to change { registry_class.count }
          expect(result).to be_falsey
        end
      end
    end
  end

  describe '#execute for a MergeRequestDiff that transitions out of scope (without_files)' do
    let(:batch_size) { 100 }
    let(:service) { described_class.new(Geo::MergeRequestDiffRegistry, batch_size: batch_size) }

    let!(:merge_request_diff) { create(:merge_request_diff, :external, external_diff_store: ::ObjectStorage::Store::LOCAL) }
    let!(:registry) { create(:geo_merge_request_diff_registry, merge_request_diff_id: merge_request_diff.id) }

    before do
      # Simulates DeleteDiffFilesWorker#clean!: the record survives but leaves
      # `available_replicables` (`has_external_diffs`), which requires `with_files`.
      merge_request_diff.clean!
    end

    it 'removes the registry for the now out-of-scope record', :sidekiq_inline, :aggregate_failures do
      expect(merge_request_diff).to be_without_files
      expect(MergeRequestDiff.has_external_diffs).not_to include(merge_request_diff)
      expect(Geo::MergeRequestDiffRegistry.where(merge_request_diff_id: merge_request_diff.id)).not_to be_empty

      service.execute

      expect(Geo::MergeRequestDiffRegistry.where(merge_request_diff_id: merge_request_diff.id)).to be_empty
    end
  end

  context 'when container registry is enabled' do
    before do
      stub_container_registry_config(enabled: true)
      # Stub :supports_gitlab_api? for avoiding the dummy-client token build
      # in `base_client#with_dummy_client` when RootStatisticsWorker runs inline
      allow(ContainerRegistry::GitlabApiClient).to receive(:supports_gitlab_api?).and_return(false)
    end

    # One shared project keeps factories from building a project per record. These classes
    # need their own: the model is Project itself, or it allows only one record per project
    # (or open MR per branch).
    own_project_classes, shared_project_classes =
      ::Geo::Secondary::RegistryConsistencyWorker::REGISTRY_CLASSES.partition do |klass|
        [
          Geo::DesignManagementRepositoryRegistry,
          Geo::MergeRequestDiffRegistry,
          Geo::ProjectRepositoryRegistry, # model is Project
          Geo::ProjectWikiRepositoryRegistry
        ].include?(klass)
      end

    context 'with a shared default project', factory_default: :keep do
      let_it_be(:default_project) { create_default(:project) }

      shared_project_classes.each do |klass|
        it_behaves_like 'registry consistency service', klass
      end
    end

    own_project_classes.each do |klass|
      it_behaves_like 'registry consistency service', klass
    end
  end

  context 'when container registry is disabled' do
    before do
      stub_container_registry_config(enabled: false)
    end

    it 'does not create a ContainerRepositoryRegistry' do
      container_repository = create(:container_repository)

      described_class.new(Geo::ContainerRepositoryRegistry, batch_size: 100).execute

      expect(
        Geo::ContainerRepositoryRegistry.where(container_repository_id: container_repository.id)
      ).to be_empty
    end
  end
end
