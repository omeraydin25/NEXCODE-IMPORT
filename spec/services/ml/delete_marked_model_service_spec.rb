# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ml::DeleteMarkedModelService, :aggregate_failures, feature_category: :mlops do
  let_it_be(:project) { create(:project) }
  let_it_be(:other_version) { create(:ml_model_versions, model: create(:ml_models, project: project)) }

  let(:model) { create(:ml_models, :with_versions, project: project, deleted_on: Time.current) }
  let(:max_rows) { 100 }
  let(:max_marked_rows) { 100 }
  let(:runtime_limiter) { Gitlab::Metrics::RuntimeLimiter.new(1.minute) }
  let(:service) do
    described_class.new(model, max_rows: max_rows, max_marked_rows: max_marked_rows, runtime_limiter: runtime_limiter)
  end

  subject(:execute) { service.execute }

  before do
    stub_const("#{described_class}::BATCH_PAUSE", 0)
    stub_const("#{described_class}::BATCH_SIZE", 1)
  end

  describe '#execute' do
    it 'deletes the versions and their metadata, unlinks their runs and deletes the model' do
      versions = model.versions.to_a
      create(:ml_model_version_metadata, model_version: versions.first)
      candidates = versions.map(&:candidate)
      experiment = model.default_experiment

      expect(execute.payload).to eq(completed: true)
      expect(service.written_rows).to eq(5)
      expect(Ml::ModelVersion.where(id: versions)).to be_empty
      expect(Ml::ModelVersionMetadata.where(model_version_id: versions)).to be_empty
      expect(Ml::Candidate.where(id: candidates).pluck(:model_version_id)).to match_array([nil, nil])
      expect(Ml::Model.find_by(id: model.id)).to be_nil
      expect(experiment.reload).to have_attributes(model_id: nil, deleted_on: be_present)
      expect(other_version.reload).to be_present
    end

    it 'unlinks and keeps a run that another experiment holds' do
      run = model.versions.first.candidate
      run.update_column(:experiment_id, create(:ml_experiments, project: project).id)

      execute

      expect(run.reload).to have_attributes(model_version_id: nil)
    end

    it 'locks each batch of versions before it unlinks their runs' do
      model

      log = ActiveRecord::QueryRecorder.new { execute }.log
      version_locks = log.each_index.select { |i| log[i].match?(/FROM "ml_model_versions".*FOR UPDATE/) }
      unlinks = log.each_index.select { |i| log[i].start_with?('UPDATE "ml_candidates"') }

      expect(unlinks.size).to eq(2)
      expect(version_locks.size).to eq(unlinks.size + 1)
      expect(version_locks.first(unlinks.size).zip(unlinks)).to all(satisfy { |lock, unlink| lock < unlink })
    end

    it 'destroys the version packages that have no files' do
      package = create(:ml_model_package, project: project, name: model.name)
      model.versions.first.update_column(:package_id, package.id)

      execute

      expect(Packages::Package.find_by(id: package.id)).to be_nil
      expect(service.marked_rows).to eq(1)
    end

    it 'marks the version packages and their files for destruction' do
      package = create(:ml_model_package, project: project, name: model.name)
      package_file = create(:package_file, package: package)
      other_package_file = create(:package_file, package: create(:ml_model_package, project: project))
      model.versions.first.update_column(:package_id, package.id)

      execute

      expect(package.reload).to be_pending_destruction
      expect(package_file.reload).to be_pending_destruction
      expect(other_package_file.reload).not_to be_pending_destruction
      expect(service.marked_rows).to eq(2)
    end

    context 'when the model has no default experiment' do
      before do
        allow(model).to receive(:default_experiment).and_return(nil)
      end

      it 'deletes the model' do
        expect(execute.payload).to eq(completed: true)
        expect(Ml::Model.find_by(id: model.id)).to be_nil
      end
    end

    context 'when a version is added after the last batch' do
      it 'keeps the model and the version so that the worker queues the model again' do
        allow(service).to receive(:delete_versions) do
          create(:ml_model_versions, model: model)
          true
        end

        expect(execute.payload).to eq(completed: false)
        expect(Ml::Model.find_by(id: model.id)).to be_present
        expect(model.versions.count).to eq(3)
      end
    end

    context 'when the batch reaches the marking limit' do
      let(:max_marked_rows) { 1 }

      before do
        model.versions.each do |version|
          version.update_column(:package_id, create(:ml_model_package, project: project).id)
        end
      end

      it 'stops before the next batch and keeps the model' do
        expect(execute.payload).to eq(completed: false)
        expect(model.versions.count).to eq(1)
      end
    end

    context 'when the batch reaches the row limit' do
      let(:max_rows) { 2 }

      it 'stops before the next batch and keeps the model' do
        expect(execute.payload).to eq(completed: false)
        expect(model.versions.count).to eq(1)
        expect(model.reload.default_experiment.model_id).to eq(model.id)
      end
    end

    context 'when the runtime limit is reached' do
      before do
        allow(runtime_limiter).to receive(:over_time?).and_return(true)
      end

      it 'deletes nothing' do
        expect(execute.payload).to eq(completed: false)
        expect(model.versions.count).to eq(2)
      end
    end
  end
end
