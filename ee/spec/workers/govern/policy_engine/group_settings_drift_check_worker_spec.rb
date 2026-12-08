# frozen_string_literal: true

require 'spec_helper'

# Each batch job carries a deduplication lock, which has to be cleared
# between examples.
RSpec.describe Govern::PolicyEngine::GroupSettingsDriftCheckWorker, :clean_gitlab_redis_queues_metadata,
  feature_category: :security_policy_management do
  let_it_be(:organization) { create(:organization) }
  let_it_be(:group) { create(:group, organization: organization) }
  let_it_be(:project) { create(:project, group: group) }

  let(:drift_check_trigger) { 'project.scheduled_settings_drift_check' }
  let(:batch_worker) { Govern::PolicyEngine::ProjectBatchSettingsDriftCheckWorker }
  let(:job_args) { [organization.id, group.id, [policy.id]] }

  let!(:policy) do
    create(:govern_policy, namespace: group, organization: organization, trigger_type: drift_check_trigger,
      mode: :enforce)
  end

  subject(:worker) { described_class.new }

  include_context 'with the policy store experiment active'
  # The idempotency shared example runs the enqueued batch jobs inline.
  include_context 'with a stand-in policy engine'

  before do
    opt_root_group_into_policy_store!(group)
  end

  it_behaves_like 'an idempotent worker'

  it 'runs the group and passes the targeted policy on' do
    worker.perform(organization.id, group.id, [policy.id], policy.id)

    expect(batch_worker.jobs.pluck('args')).to contain_exactly([organization.id, [project.id], policy.id])
  end

  it 'reads no policies unless the organization and the group exist, and the license feature and the flag are on' do
    expect(::Gitlab::PolicyStore).not_to receive(:list)

    stub_licensed_features(security_orchestration_policies: false)
    worker.perform(organization.id, group.id, [policy.id])

    stub_licensed_features(security_orchestration_policies: true)
    worker.perform(non_existing_record_id, group.id, [policy.id])
    worker.perform(organization.id, non_existing_record_id, [policy.id])
    worker.perform(organization.id, create(:group, organization: create(:organization)).id, [policy.id])

    stub_feature_flags(policy_store_settings_drift_check: false)
    worker.perform(organization.id, group.id, [policy.id])
  end

  context 'when the projects of a policy cannot be listed because of a temporary error' do
    let(:resolver) { instance_double(Govern::PolicyEngine::ScopedProjectsResolver) }

    before do
      allow(Govern::PolicyEngine::ScopedProjectsResolver).to receive(:new).and_call_original
      allow(Govern::PolicyEngine::ScopedProjectsResolver).to receive(:new)
        .with(have_attributes(id: policy.id)).and_return(resolver)
      allow(resolver).to receive(:each_candidate_batch).and_raise(ActiveRecord::QueryCanceled, 'timeout')
    end

    it 'schedules the other policies and retries only the failed one later', :aggregate_failures do
      subgroup_project = create(:project, group: create(:group, parent: group))
      other_policy = create(:govern_policy, namespace: subgroup_project.group, organization: organization,
        trigger_type: drift_check_trigger, mode: :enforce)

      worker.perform(organization.id, group.id, [policy.id, other_policy.id])

      expect(batch_worker.jobs.pluck('args')).to contain_exactly([organization.id, [subgroup_project.id], nil])
      expect(described_class.jobs.pluck('args')).to contain_exactly([organization.id, group.id, [policy.id], nil])
    end

    it 'fails the job with the failed ids and the cause when no active policy could be scheduled' do
      disabled_policy = create(:govern_policy, namespace: group, organization: organization,
        trigger_type: drift_check_trigger, mode: :enforce, lifecycle_state: :disabled)

      expect { worker.perform(organization.id, group.id, [policy.id, disabled_policy.id]) }
        .to raise_error(described_class::PoliciesNotScheduledError, "policies not scheduled: #{policy.id}") do |error|
          expect(error.cause).to be_a(ActiveRecord::QueryCanceled)
        end
    end
  end
end
