# frozen_string_literal: true

require 'spec_helper'

RSpec.describe WorkItems::BroadcastAiSessionChangeWorker, feature_category: :planning_views do
  let_it_be(:group) { create(:group) }
  let_it_be(:project) { create(:project, group: group) }
  let_it_be(:work_item) { create(:work_item, project: project) }

  it_behaves_like 'worker with data consistency', described_class, data_consistency: :delayed

  it 'defers on the database health signal of the tables it reads' do
    expect(described_class.database_health_check_attrs).to include(
      gitlab_schema: :gitlab_main_org, tables: [:issues, :namespaces], delay_by: 1.minute
    )
  end

  it 'drops duplicates that are still scheduled' do
    expect(described_class.get_deduplicate_strategy).to eq(:until_executing)
    expect(described_class.get_deduplication_options).to include(including_scheduled: true)
  end

  describe '#perform' do
    let(:broadcast_service) { instance_double(WorkItems::NamespaceChanges::BroadcastService, execute: nil) }

    before do
      allow(WorkItems::NamespaceChanges::BroadcastService).to receive(:new).and_return(broadcast_service)
    end

    it_behaves_like 'an idempotent worker' do
      let(:job_args) { [work_item.id] }

      it 'broadcasts the change' do
        perform_idempotent_work

        expect(WorkItems::NamespaceChanges::BroadcastService).to have_received(:new)
          .with(work_item, action: :updated, updated_changes: %w[ai_session]).at_least(:once)
        expect(broadcast_service).to have_received(:execute).at_least(:once)
      end
    end

    it 'does nothing when the work item no longer exists' do
      described_class.new.perform(non_existing_record_id)

      expect(WorkItems::NamespaceChanges::BroadcastService).not_to have_received(:new)
    end

    context 'when the work_items_realtime_ai_sessions feature flag is disabled' do
      before do
        stub_feature_flags(work_items_realtime_ai_sessions: false)
      end

      it 'does not broadcast' do
        described_class.new.perform(work_item.id)

        expect(WorkItems::NamespaceChanges::BroadcastService).not_to have_received(:new)
      end
    end

    context 'when the feature flag is enabled for another root namespace' do
      before do
        stub_feature_flags(work_items_realtime_ai_sessions: create(:group))
      end

      it 'does not broadcast' do
        described_class.new.perform(work_item.id)

        expect(WorkItems::NamespaceChanges::BroadcastService).not_to have_received(:new)
      end
    end
  end
end
