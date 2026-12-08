# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Analytics::CycleAnalytics::ConsistencyWorker, feature_category: :value_stream_management do
  before do
    stub_feature_flags(vsa_reduced_cron_limits: false)
  end

  let(:worker) { described_class.new }

  def run_worker
    worker.perform
  end

  context 'when no pending aggregation records present' do
    before do
      expect(Analytics::CycleAnalytics::Aggregation).to receive(:load_batch).once.and_call_original
    end

    it 'does nothing' do
      freeze_time do
        aggregation = create(:cycle_analytics_aggregation, last_consistency_check_updated_at: 5.minutes.from_now)

        expect { worker.perform }.not_to change { aggregation.reload }
      end
    end
  end

  context 'when pending aggregation records present' do
    it 'invokes the consistency services' do
      aggregation1 = create(:cycle_analytics_aggregation, last_consistency_check_updated_at: 5.minutes.ago)
      aggregation2 = create(:cycle_analytics_aggregation, last_consistency_check_updated_at: 10.minutes.ago)

      freeze_time do
        worker.perform

        expect(aggregation1.reload.last_consistency_check_updated_at).to eq(Time.current)
        expect(aggregation2.reload.last_consistency_check_updated_at).to eq(Time.current)
      end
    end
  end

  context 'when worker is over time' do
    it 'breaks at the second iteration due to overtime, saving cursor information' do
      aggregation1 = create(:cycle_analytics_aggregation, last_consistency_check_updated_at: 15.minutes.ago)
      aggregation2 = create(:cycle_analytics_aggregation, last_consistency_check_updated_at: 10.minutes.ago)
      original_aggregation2_timestamp = aggregation2.reload.last_consistency_check_updated_at

      first_monotonic_time = 100
      second_monotonic_time = first_monotonic_time + described_class::MAX_RUNTIME.to_i + 10

      service_response = ServiceResponse.success

      allow(Gitlab::Metrics::System).to receive(:monotonic_time).and_return(first_monotonic_time, second_monotonic_time)
      expect(worker).to receive(:run_consistency_check_services).once.and_return(service_response)

      freeze_time do
        worker.perform

        expect(aggregation1.reload.last_consistency_check_updated_at).to eq(Time.current)
        expect(aggregation2.reload.last_consistency_check_updated_at).to eq(original_aggregation2_timestamp)
      end
    end
  end

  context 'when the service runs out of time' do
    def expire_run_after_first_aggregation
      # Advancing on the first processed aggregation rather than on a call count keeps this
      # independent of how many times the workers read the clock.
      elapsed = 0
      allow(Gitlab::Metrics::System).to receive(:monotonic_time) { 100 + elapsed }
      allow(worker).to receive(:run_consistency_check_services).and_wrap_original do |original, *args|
        original.call(*args).tap { elapsed = described_class::MAX_RUNTIME.to_i + 10 }
      end
    end

    it 'stops while processing a batch, saving cursor information, and restart from where it left on the next run' do
      aggregation1 = create(:cycle_analytics_aggregation, last_consistency_check_updated_at: 15.minutes.ago)
      aggregation2 = create(:cycle_analytics_aggregation, last_consistency_check_updated_at: 10.minutes.ago)
      original_aggregation1_timestamp = aggregation1.reload.last_consistency_check_updated_at
      original_aggregation2_timestamp = aggregation2.reload.last_consistency_check_updated_at

      issues_consistency_service_response = ServiceResponse.success(payload: {
        reason: :limit_reached,
        stage_event_hash_id: 123,
        model: ::Issue,
        cursor: {
          'start_event_timestamp' => 18.minutes.ago.floor(3),
          'end_event_timestamp' => 7.minutes.ago.floor(3),
          'issue_id' => 321
        }
      })
      issues_consistency_service = instance_double(Analytics::CycleAnalytics::ConsistencyCheckService)

      expect(Analytics::CycleAnalytics::ConsistencyCheckService).to receive(:new)
        .twice
        .with(namespace: aggregation1.namespace, event_model: Analytics::CycleAnalytics::IssueStageEvent)
        .and_return(issues_consistency_service)

      expect(issues_consistency_service).to receive(:execute).once.and_return(issues_consistency_service_response)

      freeze_time do
        expire_run_after_first_aggregation
        worker.perform

        expect(aggregation1.reload.last_consistency_check_updated_at).to eq(original_aggregation1_timestamp)
        expect(aggregation1.last_consistency_check_issues_stage_event_hash_id).to eq(issues_consistency_service_response.payload[:stage_event_hash_id])
        expect(aggregation1.last_consistency_check_issues_start_event_timestamp).to eq(issues_consistency_service_response.payload[:cursor]['start_event_timestamp'])
        expect(aggregation1.last_consistency_check_issues_end_event_timestamp).to eq(issues_consistency_service_response.payload[:cursor]['end_event_timestamp'])
        expect(aggregation1.last_consistency_check_issues_issuable_id).to eq(issues_consistency_service_response.payload[:cursor]['issue_id'])

        expect(aggregation2.reload.last_consistency_check_updated_at).to eq(original_aggregation2_timestamp)
      end

      merge_requests_consistency_service_response = ServiceResponse.success(payload: {
        reason: :limit_reached,
        stage_event_hash_id: 1234,
        model: ::MergeRequest,
        cursor: {
          'start_event_timestamp' => 19.minutes.ago.floor(3),
          'end_event_timestamp' => 4.minutes.ago.floor(3),
          'merge_request_id' => 4321
        }
      })
      merge_requests_consistency_service = instance_double(Analytics::CycleAnalytics::ConsistencyCheckService)

      expect(Analytics::CycleAnalytics::ConsistencyCheckService).to receive(:new)
        .with(namespace: aggregation1.namespace, event_model: Analytics::CycleAnalytics::MergeRequestStageEvent)
        .and_return(merge_requests_consistency_service)

      expect(issues_consistency_service).to receive(:execute).once.and_return(ServiceResponse.success)
      expect(merge_requests_consistency_service).to receive(:execute).once.and_return(merge_requests_consistency_service_response)

      freeze_time do
        expire_run_after_first_aggregation
        worker.perform

        expect(aggregation1.reload.last_consistency_check_updated_at).to eq(original_aggregation1_timestamp)

        expect(aggregation1.last_consistency_check_merge_requests_stage_event_hash_id).to eq(merge_requests_consistency_service_response.payload[:stage_event_hash_id])
        expect(aggregation1.last_consistency_check_merge_requests_start_event_timestamp).to eq(merge_requests_consistency_service_response.payload[:cursor]['start_event_timestamp'])
        expect(aggregation1.last_consistency_check_merge_requests_end_event_timestamp).to eq(merge_requests_consistency_service_response.payload[:cursor]['end_event_timestamp'])
        expect(aggregation1.last_consistency_check_merge_requests_issuable_id).to eq(merge_requests_consistency_service_response.payload[:cursor]['merge_request_id'])

        expect(aggregation1.last_consistency_check_issues_stage_event_hash_id).to be_nil
        expect(aggregation1.last_consistency_check_issues_start_event_timestamp).to be_nil
        expect(aggregation1.last_consistency_check_issues_end_event_timestamp).to be_nil
        expect(aggregation1.last_consistency_check_issues_issuable_id).to be_nil

        expect(aggregation2.reload.last_consistency_check_updated_at).to eq(original_aggregation2_timestamp)
      end
    end
  end

  context 'when the vsa_per_aggregation_runtime_budget flag is disabled' do
    before do
      stub_feature_flags(vsa_per_aggregation_runtime_budget: false)
    end

    it 'gives each aggregation the run limiter' do
      create(:cycle_analytics_aggregation, last_consistency_check_updated_at: 15.minutes.ago)

      expect(worker).to receive(:run_consistency_check_services)
        .with(anything, have_attributes(max_runtime: described_class::MAX_RUNTIME), anything)
        .and_return(ServiceResponse.success)

      worker.perform
    end

    it 'stops the run when the service reports its limit was reached' do
      create(:cycle_analytics_aggregation, last_consistency_check_updated_at: 15.minutes.ago)
      create(:cycle_analytics_aggregation, last_consistency_check_updated_at: 10.minutes.ago)

      limit_reached = ServiceResponse.success(payload: {
        reason: :limit_reached, stage_event_hash_id: 123, model: ::Issue,
        cursor: { 'start_event_timestamp' => 18.minutes.ago.floor(3), 'end_event_timestamp' => 7.minutes.ago.floor(3),
                  'issue_id' => 321 }
      })
      calls = 0
      allow(worker).to receive(:run_consistency_check_services) do |*|
        calls += 1
        raise 'the run did not stop' if calls > 2

        # a service only reports its limit once the run limiter is over time
        over_time = Gitlab::Metrics::System.monotonic_time + described_class::MAX_RUNTIME.to_i + 10
        allow(Gitlab::Metrics::System).to receive(:monotonic_time).and_return(over_time)
        limit_reached
      end

      worker.perform

      expect(calls).to eq(1)
    end
  end

  context 'when one aggregation reaches its own limit' do
    it 'keeps processing the rest of the batch' do
      aggregation1 = create(:cycle_analytics_aggregation, last_consistency_check_updated_at: 15.minutes.ago)
      aggregation2 = create(:cycle_analytics_aggregation, last_consistency_check_updated_at: 10.minutes.ago)

      limit_reached = ServiceResponse.success(payload: {
        reason: :limit_reached,
        stage_event_hash_id: 123,
        model: ::Issue,
        cursor: {
          'start_event_timestamp' => 18.minutes.ago.floor(3),
          'end_event_timestamp' => 7.minutes.ago.floor(3),
          'issue_id' => 321
        }
      })

      # Only the first call is capped, so the worker still drains the batch and stops.
      processed = []
      allow(worker).to receive(:run_consistency_check_services) do |namespace, _runtime_limiter, _cursor_data|
        processed << namespace
        processed.size == 1 ? limit_reached : ServiceResponse.success
      end

      freeze_time do
        worker.perform

        # A capped aggregation keeps its old timestamp, so both are only stamped if the run carried on.
        expect(processed.first(2)).to match_array([aggregation1.namespace, aggregation2.namespace])
        expect(aggregation1.reload.last_consistency_check_updated_at).to eq(Time.current)
        expect(aggregation2.reload.last_consistency_check_updated_at).to eq(Time.current)
      end
    end
  end

  context 'when the service stops on an unknown model' do
    it 'raises an error' do
      create(:cycle_analytics_aggregation, last_consistency_check_updated_at: 15.minutes.ago)

      service_response = ServiceResponse.success(payload: { reason: :limit_reached, model: ::Project, cursor: {} })
      allow(worker).to receive(:run_consistency_check_services).and_return(service_response)

      expect { worker.perform }.to raise_error(RuntimeError, 'invalid model Project')
    end
  end

  context 'when the end_event_timestamp is nil' do
    it 'does not raise missing cursor value error' do
      stub_licensed_features(cycle_analytics_for_groups: true)

      create(:cycle_analytics_aggregation, {
        last_consistency_check_updated_at: 30.minutes.ago,
        last_consistency_check_issues_stage_event_hash_id: -1,
        last_consistency_check_issues_start_event_timestamp: 1.year.ago,
        last_consistency_check_issues_end_event_timestamp: nil, # we allow nil-s here
        last_consistency_check_issues_issuable_id: -1,
        last_consistency_check_merge_requests_stage_event_hash_id: -1,
        last_consistency_check_merge_requests_start_event_timestamp: 1.year.ago,
        last_consistency_check_merge_requests_end_event_timestamp: nil, # we allow nil-s here
        last_consistency_check_merge_requests_issuable_id: -1
      })

      expect { worker.perform }.not_to raise_error
    end
  end

  it 'invokes the consistency check service for merge requests' do
    stub_licensed_features(cycle_analytics_for_groups: true)

    group = create(:group)
    stage = create(:cycle_analytics_stage, namespace: group)
    event1 = create(
      :cycle_analytics_merge_request_stage_event,
      merge_request_id: 1,
      stage_event_hash_id: stage.stage_event_hash_id,
      group_id: group.id,
      start_event_timestamp: 3.years.ago,
      end_event_timestamp: 2.years.ago
    )

    create(
      :cycle_analytics_merge_request_stage_event,
      merge_request_id: 2,
      stage_event_hash_id: stage.stage_event_hash_id,
      group_id: group.id,
      start_event_timestamp: 2.years.ago,
      end_event_timestamp: 1.year.ago
    )

    aggregation = Analytics::CycleAnalytics::Aggregation.find(group.id)
    aggregation.update!(
      last_consistency_check_updated_at: 30.minutes.ago,
      last_consistency_check_issues_stage_event_hash_id: -1,
      last_consistency_check_issues_start_event_timestamp: 1.year.ago,
      last_consistency_check_issues_end_event_timestamp: 1.year.ago,
      last_consistency_check_issues_issuable_id: -1,
      last_consistency_check_merge_requests_stage_event_hash_id: event1.stage_event_hash_id,
      last_consistency_check_merge_requests_start_event_timestamp: event1.start_event_timestamp,
      last_consistency_check_merge_requests_end_event_timestamp: event1.end_event_timestamp,
      last_consistency_check_merge_requests_issuable_id: event1.merge_request_id
    )

    worker.perform

    aggregation.reload

    expect(aggregation).to have_attributes(
      last_consistency_check_merge_requests_start_event_timestamp: nil,
      last_consistency_check_merge_requests_end_event_timestamp: nil,
      last_consistency_check_merge_requests_issuable_id: nil
    )

    merge_request_ids = Analytics::CycleAnalytics::MergeRequestStageEvent.pluck(:merge_request_id)

    # Removes the last event because the associated merge request record does not exist.
    # It keeps the first event because the cursor starts after the first event.
    expect(merge_request_ids).to eq([event1.merge_request_id])
  end

  context 'when aggregations belong to different organizations' do
    let_it_be(:organization) { create(:organization) }
    let_it_be(:other_organization) { create(:organization) }
    let_it_be(:group) { create(:group, organization: organization) }
    let_it_be(:other_group) { create(:group, organization: other_organization) }

    before do
      create(:cycle_analytics_aggregation, namespace: group, last_consistency_check_updated_at: 5.minutes.ago)
      create(:cycle_analytics_aggregation, namespace: other_group, last_consistency_check_updated_at: 5.minutes.ago)
    end

    it 'runs each aggregation in the context of its organization' do
      organization_ids = {}
      allow(Analytics::CycleAnalytics::ConsistencyCheckService).to receive(:new)
        .and_wrap_original do |original, **kwargs|
          organization_ids[kwargs[:namespace].id] = Gitlab::ApplicationContext.current['meta.organization_id']
          original.call(**kwargs)
        end

      run_worker

      expect(organization_ids).to eq(group.id => organization.id, other_group.id => other_organization.id)
    end

    it 'loads the organizations of a batch in one query' do
      recorder = ActiveRecord::QueryRecorder.new { run_worker }

      expect(recorder.log.count { |sql| sql.include?('FROM "organizations"') }).to eq(1)
    end
  end
end
