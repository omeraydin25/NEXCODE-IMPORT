# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Analytics::CycleAnalytics::StageAggregatorService, feature_category: :value_stream_management do
  before do
    stub_feature_flags(vsa_reduced_cron_limits: false)
  end

  let_it_be(:root_group) { create(:group) }
  let_it_be(:subgroup) { create(:group, parent: root_group, organization_id: root_group.organization_id) }
  let_it_be(:project) { create(:project, namespace: subgroup) }
  let_it_be_with_reload(:stage) { create(:cycle_analytics_stage, namespace: subgroup) }
  let!(:aggregation) { stage.stage_aggregation }

  def run_service
    described_class.new(aggregation: aggregation).execute
  end

  context 'when the group is not licensed' do
    it 'sets the aggregation record disabled' do
      expect { run_service }.to change { aggregation.reload.enabled }.from(true).to(false)
    end

    it 'doesnt call the DataLoaderService' do
      expect(Analytics::CycleAnalytics::DataLoaderService).not_to receive(:new)

      run_service
    end
  end

  context 'when the aggregation succeeds' do
    before do
      stub_licensed_features(cycle_analytics_for_groups: true)
    end

    context 'when nothing to aggregate' do
      it 'updates the aggregation record with metadata' do
        freeze_time do
          run_service

          expect(aggregation.reload).to have_attributes(
            runtimes_in_seconds: satisfy(&:one?),
            processed_records: [0],
            last_run_at: Time.current,
            last_merge_requests_updated_at: nil,
            last_merge_requests_id: nil,
            last_issues_updated_at: nil,
            last_issues_id: nil
          )
        end
      end

      context 'when the aggregation already contains metadata about the previous runs' do
        before do
          # we store data for the last 10 runs
          aggregation.update!(
            processed_records: Array.new(10, 1000),
            runtimes_in_seconds: Array.new(10, 100)
          )
        end

        it 'updates the statistical columns' do
          run_service

          aggregation.reload

          expect(aggregation.processed_records.length).to eq(10)
          expect(aggregation.runtimes_in_seconds.length).to eq(10)
          expect(aggregation.processed_records[-1]).to eq(0)
        end
      end
    end

    context 'when merge requests and issues are present for the configured VSA stages' do
      let!(:merge_request) { create(:merge_request, :with_merged_metrics, project: project) }

      let!(:stage) do
        create(:cycle_analytics_stage, namespace: subgroup,
          start_event_identifier: :merge_request_created,
          end_event_identifier: :merge_request_merged)
      end

      it 'updates the aggregation record with record count and the last cursor' do
        run_service

        expect(aggregation.reload).to have_attributes(
          processed_records: [1],
          last_merge_requests_updated_at: be_within(5.seconds).of(merge_request.updated_at),
          last_merge_requests_id: merge_request.id,
          last_issues_updated_at: nil,
          last_issues_id: nil
        )
      end
    end

    context 'when running with plenty of data for aggregation' do
      let_it_be(:merge_request_1) { create(:merge_request, :with_merged_metrics, :unique_branches, project: project) }
      let_it_be(:merge_request_2) { create(:merge_request, :with_merged_metrics, :unique_branches, project: project) }
      let_it_be_with_reload(:stage) do
        create(:cycle_analytics_stage, namespace: subgroup,
          start_event_identifier: :merge_request_created,
          end_event_identifier: :merge_request_merged)
      end

      before do
        stub_const('Analytics::CycleAnalytics::DataLoaderService::MAX_UPSERT_COUNT', 1)
        stub_const('Analytics::CycleAnalytics::DataLoaderService::UPSERT_LIMIT', 1)
        stub_const('Analytics::CycleAnalytics::DataLoaderService::BATCH_LIMIT', 1)
      end

      context 'when aggregation is not finished' do
        it 'persists the cursor attributes' do
          run_service

          expect(aggregation.reload).to have_attributes(
            processed_records: [1],
            last_merge_requests_updated_at: be_within(5.seconds).of(merge_request_1.updated_at),
            last_merge_requests_id: merge_request_1.id,
            last_issues_updated_at: nil,
            last_issues_id: nil
          )
        end
      end

      context 'when aggregation is finished during the second run' do
        it 'marks aggregation as completed' do
          3.times { run_service }

          expect(aggregation.reload).to have_attributes(
            processed_records: [1, 1, 0],
            last_completed_at: be_within(5.seconds).of(merge_request_2.updated_at)
          )
        end
      end
    end
  end

  context 'when the stage is edited while the aggregation is loaded or running' do
    let_it_be_with_reload(:edited_stage) do
      create(:cycle_analytics_stage, namespace: subgroup, name: 'edited',
        start_event_identifier: :merge_request_created, end_event_identifier: :merge_request_merged)
    end

    let(:edited_events) do
      {
        start_event_identifier: :merge_request_merged,
        end_event_identifier: :merge_request_first_deployed_to_production
      }
    end

    def stored_aggregation
      Analytics::CycleAnalytics::StageAggregation.find(edited_stage.id)
    end

    before do
      stub_licensed_features(cycle_analytics_for_groups: true)

      stored_aggregation.update!(
        last_merge_requests_id: 7, last_merge_requests_updated_at: 1.hour.ago, last_run_at: 1.hour.ago
      )
    end

    it 'does not start from a cursor that an edit reset after the aggregation was loaded' do
      loaded_before_edit = stored_aggregation
      edited_stage.update!(edited_events)

      expect(Analytics::CycleAnalytics::DataLoaderService).to receive(:new)
        .with(hash_including(context: have_attributes(cursor: {}))).and_call_original

      described_class.new(aggregation: loaded_before_edit).execute
    end

    it 'keeps the reset when the stage is edited during the run' do
      allow_next_instance_of(Analytics::CycleAnalytics::DataLoaderService) do |loader|
        allow(loader).to receive(:execute).and_wrap_original do |original, *args|
          original.call(*args).tap { edited_stage.update!(edited_events) }
        end
      end

      described_class.new(aggregation: stored_aggregation).execute

      expect(stored_aggregation).to have_attributes(
        last_completed_at: nil, last_run_at: nil, processed_records: [],
        last_merge_requests_id: nil, last_merge_requests_updated_at: nil
      )
    end

    it 'keeps the reset when the stage is edited right after the aggregation is reloaded' do
      aggregation = stored_aggregation
      allow(aggregation).to receive(:reload).and_wrap_original do |original, *args|
        original.call(*args).tap { edited_stage.update!(edited_events) }
      end

      described_class.new(aggregation: aggregation).execute

      expect(stored_aggregation).to have_attributes(last_completed_at: nil, last_merge_requests_id: nil)
    end

    it 'saves the run when the stage is not edited' do
      described_class.new(aggregation: stored_aggregation).execute

      expect(stored_aggregation).to have_attributes(last_completed_at: be_present, processed_records: [0])
    end

    it 'does not fail when the stage is removed during the run' do
      allow_next_instance_of(Analytics::CycleAnalytics::DataLoaderService) do |loader|
        allow(loader).to receive(:execute).and_wrap_original do |original, *args|
          original.call(*args).tap { Analytics::CycleAnalytics::Stage.find(edited_stage.id).destroy! }
        end
      end

      expect { described_class.new(aggregation: stored_aggregation).execute }.not_to raise_error
    end

    it 'does nothing when the stage is removed after the aggregation was loaded' do
      loaded_before_removal = stored_aggregation
      Analytics::CycleAnalytics::Stage.find(edited_stage.id).destroy!

      expect(Analytics::CycleAnalytics::DataLoaderService).not_to receive(:new)
      expect { described_class.new(aggregation: loaded_before_removal).execute }.not_to raise_error
    end

    it 'does nothing when the aggregation is removed after the stage is loaded' do
      aggregation = stored_aggregation
      allow(aggregation).to receive(:reload).and_wrap_original do |original, *args|
        Analytics::CycleAnalytics::StageAggregation.where(stage_id: edited_stage.id).delete_all
        original.call(*args)
      end

      expect(Analytics::CycleAnalytics::DataLoaderService).not_to receive(:new)
      expect { described_class.new(aggregation: aggregation).execute }.not_to raise_error
    end

    it 'reads the flag once per run, so a flip during the run does not split the guard' do
      allow(Feature).to receive(:enabled?).and_call_original
      allow_next_instance_of(Analytics::CycleAnalytics::DataLoaderService) do |loader|
        allow(loader).to receive(:execute).and_wrap_original do |original, *args|
          stub_feature_flags(vsa_reset_stage_aggregation_on_hash_change: false)
          original.call(*args)
        end
      end

      described_class.new(aggregation: stored_aggregation).execute

      expect(Feature).to have_received(:enabled?)
        .with(:vsa_reset_stage_aggregation_on_hash_change, anything).once
    end

    it 'takes the share lock inside a transaction' do
      stage_class = Analytics::CycleAnalytics::Stage
      in_transaction = false
      locked_in_transaction = nil

      allow(stage_class).to receive(:transaction).and_wrap_original do |original, *args, &block|
        original.call(*args) do
          in_transaction = true
          block.call
        ensure
          in_transaction = false
        end
      end
      allow(stage_class).to receive(:share_lock_with_hash?).and_wrap_original do |original, *args|
        locked_in_transaction = in_transaction
        original.call(*args)
      end

      described_class.new(aggregation: stored_aggregation).execute

      expect(locked_in_transaction).to be(true)
    end

    context 'when the vsa_reset_stage_aggregation_on_hash_change feature flag is disabled' do
      before do
        stub_feature_flags(vsa_reset_stage_aggregation_on_hash_change: false)
      end

      it 'saves the run without reloading the aggregation or locking the stage' do
        aggregation = stored_aggregation
        expect(aggregation).not_to receive(:reload)
        expect(Analytics::CycleAnalytics::Stage).not_to receive(:share_lock_with_hash?)

        described_class.new(aggregation: aggregation).execute

        expect(stored_aggregation).to have_attributes(last_completed_at: be_present, processed_records: [0])
      end

      it 'saves the run even when the stage is edited during it' do
        allow_next_instance_of(Analytics::CycleAnalytics::DataLoaderService) do |loader|
          allow(loader).to receive(:execute).and_wrap_original do |original, *args|
            original.call(*args).tap { edited_stage.update!(edited_events) }
          end
        end

        described_class.new(aggregation: stored_aggregation).execute

        expect(stored_aggregation).to have_attributes(last_completed_at: be_present)
      end
    end

    it 'takes a share lock on the stage before saving' do
      recorder = ActiveRecord::QueryRecorder.new do
        described_class.new(aggregation: stored_aggregation).execute
      end

      expect(recorder.log).to include(a_string_matching(/FROM "analytics_cycle_analytics_group_stages".*FOR SHARE/))
    end
  end
end
