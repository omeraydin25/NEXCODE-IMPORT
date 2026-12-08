# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Search::Elastic::GroupActiveStateWorker, feature_category: :global_search do
  let_it_be(:parent) { create(:group) }
  let_it_be(:child) { create(:group, parent: parent) }
  let_it_be(:grandchild) { create(:group, parent: child) }
  let_it_be(:unrelated) { create(:group) }

  subject(:worker) { described_class.new }

  before do
    stub_ee_application_setting(elasticsearch_indexing: true)
  end

  it 'tracks the group and every descendant' do
    expect(::Elastic::ProcessBookkeepingService).to receive(:track!) do |*refs|
      expect(refs).to include(parent, child, grandchild)
      expect(refs).not_to include(unrelated)
    end

    worker.perform(parent.id)
  end

  context 'with descendant projects' do
    let_it_be(:parent_project) { create(:project, group: parent) }
    let_it_be(:grandchild_project) { create(:project, group: grandchild) }
    let_it_be(:unrelated_project) { create(:project, group: unrelated) }

    let(:tracked) { [] }

    before do
      allow(::Elastic::ProcessBookkeepingService).to receive(:track!) { |*refs| tracked.concat(refs) }
    end

    it 'tracks every descendant project', :aggregate_failures do
      worker.perform(parent.id)

      expect(tracked).to include(parent_project, grandchild_project)
      expect(tracked).not_to include(unrelated_project)
    end

    it 'skips projects that are not indexed' do
      expect_next_found_instances_of(Project, 2) do |project|
        expect(project).to receive(:use_elasticsearch?).and_return(false)
      end

      worker.perform(parent.id)

      expect(tracked).to match_array([parent, child, grandchild])
    end

    it 'skips projects that are pending delete' do
      deleting = create(:project, group: child, pending_delete: true)
      # Creating the project tracks it through the indexing callbacks, so only what the
      # worker itself tracks should count here.
      tracked.clear

      worker.perform(parent.id)

      expect(tracked).not_to include(deleting)
    end

    context 'with more namespaces than the batch size' do
      before do
        stub_const("#{described_class}::BATCH_SIZE", 2)
      end

      it 'tracks every descendant group and project across batches' do
        worker.perform(parent.id)

        expect(tracked).to match_array([parent, child, grandchild, parent_project, grandchild_project])
      end
    end
  end

  context 'when indexing is disabled' do
    before do
      stub_ee_application_setting(elasticsearch_indexing: false)
    end

    it 'does nothing' do
      expect(::Elastic::ProcessBookkeepingService).not_to receive(:track!)

      worker.perform(parent.id)
    end
  end

  context 'when the group no longer exists' do
    it 'does nothing' do
      expect(::Elastic::ProcessBookkeepingService).not_to receive(:track!)

      worker.perform(non_existing_record_id)
    end
  end

  context 'when the group is not indexed' do
    before do
      allow_next_found_instance_of(Group) do |group|
        allow(group).to receive(:use_elasticsearch?).and_return(false)
      end
    end

    it 'does nothing' do
      expect(::Elastic::ProcessBookkeepingService).not_to receive(:track!)

      worker.perform(parent.id)
    end
  end

  # Under limited indexing a subgroup can be indexed while its parent is not. The parent's
  # change is exactly what makes the subgroup's document stale, so the check has to run per
  # descendant rather than once on the group that changed.
  context 'with limited indexing' do
    let_it_be(:parent_project) { create(:project, group: parent) }
    let_it_be(:grandchild_project) { create(:project, group: grandchild) }

    let(:tracked) { [] }

    before do
      stub_ee_application_setting(elasticsearch_limit_indexing: true)
      # Redis-backed and keyed by record id, which let_it_be reuses across examples.
      ::Search::Elastic::ElasticsearchEnabledCache.delete(:namespace)
      ::Search::Elastic::ElasticsearchEnabledCache.delete(:project)
      allow(::Elastic::ProcessBookkeepingService).to receive(:track!) { |*refs| tracked.concat(refs) }
    end

    it 'tracks indexed descendants even when the changed group is not indexed', :aggregate_failures do
      create(:elasticsearch_indexed_namespace, namespace: child)

      worker.perform(parent.id)

      expect(tracked).to include(child, grandchild)
      expect(tracked).not_to include(parent)
    end

    # Projects resolve limited indexing through their own cache key, so an indexed
    # ancestor has to be what decides this, not the project's own namespace.
    it 'tracks projects under an indexed ancestor and skips the rest', :aggregate_failures do
      create(:elasticsearch_indexed_namespace, namespace: child)

      worker.perform(parent.id)

      expect(tracked).to include(grandchild_project)
      expect(tracked).not_to include(parent_project)
    end

    it 'does nothing when no group in the hierarchy is indexed' do
      worker.perform(parent.id)

      expect(tracked).to be_empty
    end
  end

  it_behaves_like 'an idempotent worker' do
    let(:job_args) { [parent.id] }
  end
end
