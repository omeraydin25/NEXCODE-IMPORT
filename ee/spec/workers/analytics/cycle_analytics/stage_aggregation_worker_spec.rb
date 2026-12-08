# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Analytics::CycleAnalytics::StageAggregationWorker, feature_category: :value_stream_management do
  before do
    stub_feature_flags(vsa_reduced_cron_limits: false)
  end

  subject(:worker) { described_class.new }

  it_behaves_like 'an idempotent worker'

  def run_worker
    worker.perform
  end

  context 'when the loaded batch is empty' do
    it 'does nothing' do
      expect(Analytics::CycleAnalytics::StageAggregatorService).not_to receive(:new)

      worker.perform
    end
  end

  it 'limits each aggregation to its own runtime budget' do
    create(:cycle_analytics_stage_aggregation)

    expect(Analytics::CycleAnalytics::StageAggregatorService).to receive(:new)
      .with(hash_including(runtime_limiter: have_attributes(max_runtime: 60.seconds)))
      .and_call_original

    run_worker
  end

  context 'when the vsa_per_aggregation_runtime_budget flag is disabled' do
    it 'gives each aggregation the run limiter' do
      stub_feature_flags(vsa_per_aggregation_runtime_budget: false)
      create(:cycle_analytics_stage_aggregation)

      expect(Analytics::CycleAnalytics::StageAggregatorService).to receive(:new)
        .with(hash_including(runtime_limiter: have_attributes(max_runtime: described_class::MAX_RUNTIME)))
        .and_call_original

      run_worker
    end
  end

  it 'invokes the StageAggregatorService' do
    aggregation = create(:cycle_analytics_stage_aggregation)

    expect(Analytics::CycleAnalytics::StageAggregatorService).to receive(:new)
      .with(
        aggregation: aggregation,
        runtime_limiter: instance_of(Gitlab::Metrics::RuntimeLimiter)
      )
      .and_call_original

    worker.perform
  end

  it 'breaks at the second iteration due to overtime' do
    create_list(:cycle_analytics_stage_aggregation, 2)

    first_monotonic_time = 100
    second_monotonic_time = first_monotonic_time + described_class.const_get(:MAX_RUNTIME, false).to_i + 10

    allow(Gitlab::Metrics::System).to receive(:monotonic_time).and_return(first_monotonic_time, second_monotonic_time)
    expect(Analytics::CycleAnalytics::StageAggregatorService).to receive(:new).and_call_original.exactly(:once)

    worker.perform
  end

  context 'when aggregations belong to different organizations' do
    let_it_be(:organization) { create(:organization) }
    let_it_be(:other_organization) { create(:organization) }
    let_it_be(:group) { create(:group, organization: organization) }
    let_it_be(:other_group) { create(:group, organization: other_organization) }

    before do
      create(:cycle_analytics_stage_aggregation, namespace: group)
      create(:cycle_analytics_stage_aggregation, namespace: other_group)
    end

    it 'runs each aggregation in the context of its organization' do
      organization_ids = {}
      allow(Analytics::CycleAnalytics::StageAggregatorService).to receive(:new)
        .and_wrap_original do |original, **kwargs|
          organization_ids[kwargs[:aggregation].group_id] = Gitlab::ApplicationContext.current['meta.organization_id']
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
