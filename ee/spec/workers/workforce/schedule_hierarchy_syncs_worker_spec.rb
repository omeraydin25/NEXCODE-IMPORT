# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Workforce::ScheduleHierarchySyncsWorker, :clean_gitlab_redis_concurrency_limit,
  feature_category: :value_stream_management do
  let_it_be(:group) { create(:group) }
  let_it_be(:other_group) { create(:group) }
  let_it_be(:integration) { create(:workday_integration, group: group) }
  let_it_be(:inactive_integration) { create(:workday_integration, active: false, group: create(:group)) }

  subject(:perform) { described_class.new.perform }

  # @note Reads the enqueue calls, not the jobs: the concurrency limit can defer an immediate job while earlier
  #   examples left jobs of the worker deferred.
  # @return [Hash{Integer => Integer}] the minute each integration's sync is enqueued at
  def enqueued_minutes
    minutes = {}
    allow(Workforce::SyncHierarchiesWorker).to receive(:bulk_perform_async_with_contexts) do |integrations, **|
      integrations.each { |integration| minutes[integration.id] = 0 }
    end
    allow(Workforce::SyncHierarchiesWorker).to receive(:bulk_perform_in_with_contexts) do |delay, integrations, **|
      integrations.each { |integration| minutes[integration.id] = delay / 1.minute }
    end

    perform

    minutes
  end

  before do
    stub_licensed_features(workforce_hierarchies: true)

    allow_next_instance_of(Workforce::Sync::RunService) do |service|
      allow(service).to receive(:execute).and_return(ServiceResponse.success)
    end
  end

  it_behaves_like 'an idempotent worker'

  it 'enqueues one sync per tenant with an active and available integration' do
    expect(enqueued_minutes).to eq(integration.id => 0)
  end

  it 'enqueues the sync with the integration ID and the tenant as context' do
    expect(Workforce::SyncHierarchiesWorker).to receive(:bulk_perform_async_with_contexts) do |integrations, procs|
      expect(integrations.map { |i| procs[:arguments_proc].call(i) }).to eq([integration.id])
      expect(procs[:context_proc].call(integration)).to eq(namespace: group)
    end

    perform
  end

  describe 'spreading the syncs' do
    let_it_be(:second_integration) { create(:workday_integration, group: create(:group)) }
    let_it_be(:third_integration) { create(:workday_integration, group: create(:group)) }

    it 'starts the tenants one minute apart, across batches' do
      stub_const("#{described_class}::BATCH_SIZE", 1)

      expect(enqueued_minutes).to eq(integration.id => 0, second_integration.id => 1, third_integration.id => 2)
    end

    it 'starts again from the first minute after the spread' do
      stub_const("#{described_class}::SPREAD_MINUTES", 2)

      expect(enqueued_minutes).to eq(integration.id => 0, second_integration.id => 1, third_integration.id => 0)
    end
  end

  it 'enqueues nothing for tenants without the feature flag' do
    stub_feature_flags(workday_integration: other_group)

    expect(enqueued_minutes).to be_empty
  end

  it 'reads no other integrations' do
    create(:jira_integration, group: other_group, project: nil)

    recorder = ActiveRecord::QueryRecorder.new { perform }

    expect(recorder.log.grep(/FROM "integrations"/)).to all(include("'Integrations::Workday'"))
  end

  it 'does not query each group route separately' do
    control = ActiveRecord::QueryRecorder.new { described_class.new.perform }

    create(:workday_integration, group: create(:group))

    expect { described_class.new.perform }.not_to exceed_query_limit(control)
  end

  context 'on GitLab.com', :saas do
    let_it_be(:ultimate_integration) do
      create(:workday_integration, group: create(:group_with_plan, plan: :ultimate_plan))
    end

    let_it_be(:premium_integration) do
      create(:workday_integration, group: create(:group_with_plan, plan: :premium_plan))
    end

    before do
      enable_namespace_license_check!
    end

    it 'enqueues only tenants on a plan with the feature' do
      tenants = enqueued_minutes.keys

      expect(tenants).to include(ultimate_integration.id)
      expect(tenants).not_to include(premium_integration.id)
    end

    # Sidekiq runs the job with a request store, which holds each Organization's billing for the whole job.
    it 'does not query the plan of each tenant separately', :request_store do
      described_class.new.perform
      control = ActiveRecord::QueryRecorder.new { described_class.new.perform }

      create(:workday_integration, group: create(:group_with_plan, plan: :ultimate_plan))

      expect { described_class.new.perform }.not_to exceed_query_limit(control)
    end
  end
end
