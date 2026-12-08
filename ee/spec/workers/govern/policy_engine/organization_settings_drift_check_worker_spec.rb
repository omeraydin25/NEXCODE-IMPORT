# frozen_string_literal: true

require 'spec_helper'

# Each group and batch job carries a deduplication lock, which has to be
# cleared between examples.
RSpec.describe Govern::PolicyEngine::OrganizationSettingsDriftCheckWorker, :clean_gitlab_redis_queues_metadata,
  feature_category: :security_policy_management do
  let_it_be(:organization) { create(:organization) }
  let_it_be(:group) { create(:group, organization: organization) }
  let_it_be(:project) { create(:project, group: group) }

  let(:drift_check_trigger) { 'project.scheduled_settings_drift_check' }
  let(:group_worker) { Govern::PolicyEngine::GroupSettingsDriftCheckWorker }
  let(:job_args) { [organization.id] }

  let!(:policy) do
    create(:govern_policy, namespace: group, organization: organization, trigger_type: drift_check_trigger,
      mode: :enforce)
  end

  # The idempotency shared example runs the enqueued group and batch jobs
  # inline, which call the external engine.
  let(:engine) { instance_double(Gitlab::Glaz::GovernPolicyEngine) }

  subject(:worker) { described_class.new }

  include_context 'with the policy store experiment active'

  before do
    stub_feature_flags(security_policies_v2: true)
    opt_root_group_into_policy_store!(group)

    allow(Gitlab::Glaz).to receive(:govern_policy_engine).and_return(engine)
    allow(engine).to receive(:evaluate)
      .and_return(decisions: [], undecided_policy_ids: [], identifier: SecureRandom.uuid)
  end

  it_behaves_like 'an idempotent worker'

  it 'retries a failed job at most 3 times, because the daily sweep runs the organization again' do
    expect(described_class.sidekiq_options['retry']).to eq(3)
  end

  it 'deduplicates until executed and reschedules the colliding job once', :aggregate_failures do
    expect(described_class.get_deduplicate_strategy).to eq(:until_executed)
    expect(described_class.get_deduplication_options).to include(if_deduplicated: :reschedule_once)
  end

  it 'runs the organization and passes the targeted policy on' do
    worker.perform(organization.id, policy.id)

    expect(group_worker.jobs.pluck('args'))
      .to contain_exactly([organization.id, group.id, [policy.id], policy.id])
  end

  context 'when the daily sweep has queued a full run for the organization', :clean_gitlab_redis_shared_state do
    before do
      described_class.full_run_lease(organization.id).try_obtain
    end

    it 'skips a targeted run and leaves the lease held' do
      expect(Govern::PolicyEngine::OrganizationSettingsDriftCheckService).not_to receive(:new)

      worker.perform(organization.id, 7)

      expect(described_class.full_run_lease(organization.id).exists?).to be(true)
    end

    it 'runs the full run and releases the lease, so later targeted runs go ahead' do
      expect(Govern::PolicyEngine::OrganizationSettingsDriftCheckService).to receive(:new)
        .with(organization: organization, govern_policy_id: nil).and_call_original

      worker.perform(organization.id)

      expect(described_class.full_run_lease(organization.id).exists?).to be(false)
    end

    it 'releases the lease on a full run the feature flag was turned off for' do
      stub_feature_flags(policy_store_settings_drift_check: false)

      worker.perform(organization.id)

      expect(described_class.full_run_lease(organization.id).exists?).to be(false)
    end
  end

  context 'when the projects of an organization-wide policy cannot be listed because of a temporary error' do
    let(:batch_worker) { Govern::PolicyEngine::ProjectBatchSettingsDriftCheckWorker }
    let(:resolver) { instance_double(Govern::PolicyEngine::ScopedProjectsResolver) }

    let!(:organization_policy) do
      create(:govern_policy, :without_namespace, organization: organization, trigger_type: drift_check_trigger,
        mode: :enforce)
    end

    before do
      opt_organization_into_policy_store!(organization)

      allow(Govern::PolicyEngine::ScopedProjectsResolver).to receive(:new).and_call_original
      allow(Govern::PolicyEngine::ScopedProjectsResolver).to receive(:new)
        .with(have_attributes(id: organization_policy.id)).and_return(resolver)
      allow(resolver).to receive(:each_candidate_batch).and_raise(ActiveRecord::QueryCanceled, 'timeout')
    end

    it 'schedules the other policies and retries only the failed one later, as a targeted run',
      :aggregate_failures do
      worker.perform(organization.id)

      expect(batch_worker.jobs.pluck('args')).to contain_exactly([organization.id, [project.id], nil])
      expect(described_class.jobs.pluck('args')).to contain_exactly([organization.id, organization_policy.id])
    end

    it 'fails a targeted run, so that it is retried' do
      expect { worker.perform(organization.id, organization_policy.id) }
        .to raise_error(described_class::PolicyNotScheduledError)
    end
  end

  it 'does nothing unless the organization exists, the experiment is available to it and the flag is enabled for it' do
    other_organization = create(:organization)

    expect(Govern::PolicyEngine::OrganizationSettingsDriftCheckService).not_to receive(:new)

    worker.perform(non_existing_record_id)

    stub_feature_flags(security_policies_v2: other_organization)
    worker.perform(organization.id)

    stub_feature_flags(security_policies_v2: true, policy_store_settings_drift_check: other_organization)
    worker.perform(organization.id)
  end
end
