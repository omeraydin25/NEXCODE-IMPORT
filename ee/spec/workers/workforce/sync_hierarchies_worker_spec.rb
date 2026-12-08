# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Workforce::SyncHierarchiesWorker, feature_category: :value_stream_management do
  let_it_be(:group) { create(:group) }
  let_it_be(:integration) { create(:workday_integration, group: group) }

  let(:worker) { described_class.new }

  let(:run) { ServiceResponse.success(payload: { matched: 2, unmatched: 1, defects: 3, inserted: 3 }) }

  before do
    stub_licensed_features(workforce_hierarchies: true)

    allow_next_instance_of(Workforce::Sync::RunService) do |service|
      allow(service).to receive(:execute).and_return(run)
    end
  end

  it_behaves_like 'an idempotent worker' do
    let(:job_args) { [integration.id] }

    it 'creates one hierarchy for the tenant' do
      perform_idempotent_work

      expect(Workforce::Hierarchy.where(integration: integration).count).to eq(1)
    end
  end

  it 'logs the hierarchy it synced and the counts of the run', :aggregate_failures do
    allow(worker).to receive(:log_extra_metadata_on_done)

    worker.perform(integration.id)

    expect(worker).to have_received(:log_extra_metadata_on_done).with(:workforce_hierarchy_id, kind_of(Integer))
    expect(worker).to have_received(:log_extra_metadata_on_done).with(:sync_outcome, :success)
    expect(worker).to have_received(:log_extra_metadata_on_done).with(:matched, 2)
    expect(worker).to have_received(:log_extra_metadata_on_done).with(:unmatched, 1)
    expect(worker).to have_received(:log_extra_metadata_on_done).with(:defects, 3)
    expect(worker).not_to have_received(:log_extra_metadata_on_done).with(:inserted, anything)
  end

  context 'when the run fails' do
    let(:run) { ServiceResponse.error(message: 'The workforce hierarchy sync failed', reason: :report_invalid) }

    it 'logs the failure reason' do
      allow(worker).to receive(:log_extra_metadata_on_done)

      worker.perform(integration.id)

      expect(worker).to have_received(:log_extra_metadata_on_done).with(:sync_outcome, :report_invalid)
    end
  end

  describe 'retries exhausted' do
    let(:job) { { 'class' => described_class.name, 'args' => [integration.id] } }

    def exhaust_retries
      described_class.sidekiq_retries_exhausted_block.call(job, StandardError.new)
    end

    it 'records the failure on the hierarchy and keeps the last successful sync time', :freeze_time do
      hierarchy = create(:workforce_hierarchy, group: group, integration: integration,
        last_sync_status: :success, last_successful_sync_at: 1.day.ago)

      exhaust_retries

      expect(hierarchy.reload).to have_attributes(last_sync_status: 'failed', last_sync_failure_reason: 'apply_failed',
        last_successful_sync_at: 1.day.ago)
    end

    it 'does nothing when the tenant has no hierarchy' do
      expect { exhaust_retries }.not_to raise_error
    end
  end

  it 'logs why it skipped a sync' do
    stub_feature_flags(workday_integration: false)

    expect(worker).to receive(:log_extra_metadata_on_done).with(:skipped, :unavailable)

    worker.perform(integration.id)
  end

  it 'is deduplicated until executed and rescheduled once' do
    expect(described_class.get_deduplicate_strategy).to eq(:until_executed)
    expect(described_class.get_deduplication_options).to include(if_deduplicated: :reschedule_once)
  end

  it 'does nothing when the integration no longer exists' do
    expect(Workforce::Sync::TenantSyncService).not_to receive(:new)

    worker.perform(non_existing_record_id)
  end
end
