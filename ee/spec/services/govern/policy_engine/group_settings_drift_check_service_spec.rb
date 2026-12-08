# frozen_string_literal: true

require 'spec_helper'

# Each batch job carries a deduplication lock, which has to be cleared
# between examples.
RSpec.describe Govern::PolicyEngine::GroupSettingsDriftCheckService, :clean_gitlab_redis_queues_metadata,
  feature_category: :security_policy_management do
  let_it_be(:organization) { create(:organization) }
  let_it_be(:group) { create(:group, organization: organization) }
  let_it_be(:subgroup) { create(:group, parent: group) }
  let_it_be(:project) { create(:project, group: group) }
  let_it_be(:subgroup_project) { create(:project, group: subgroup) }

  let(:drift_check_trigger) { 'project.scheduled_settings_drift_check' }
  let(:batch_worker) { Govern::PolicyEngine::ProjectBatchSettingsDriftCheckWorker }
  let!(:policy) { create_policy(namespace: group) }

  include_context 'with the policy store experiment active'

  def create_policy(namespace:, **attributes)
    create(:govern_policy, namespace: namespace, organization: organization,
      trigger_type: drift_check_trigger, mode: :enforce, **attributes)
  end

  def execute(policy_ids)
    described_class.new(organization: organization, policy_ids: policy_ids).execute
  end

  def enqueued_args
    batch_worker.jobs.map { |job| job['args'] }
  end

  before do
    opt_root_group_into_policy_store!(group)
  end

  it 'enqueues the projects of the given policies once', :aggregate_failures do
    other_policy = create_policy(namespace: subgroup)

    expect(execute([policy.id, other_policy.id]).payload)
      .to eq(failed_policy_ids: [], attempted_count: 2, last_error: nil)
    expect(enqueued_args).to contain_exactly([organization.id, match_array([project.id, subgroup_project.id]), nil])
  end

  it 'enqueues a project once when the policies that cover it are read in different slices' do
    stub_const("#{described_class}::IDS_PER_LOOKUP", 1)
    other_policy = create_policy(namespace: subgroup)

    execute([policy.id, other_policy.id])

    expect(enqueued_args).to contain_exactly([organization.id, match_array([project.id, subgroup_project.id]), nil])
  end

  it 'leaves out a policy that is disabled or on another trigger, and an unknown id' do
    policy.update!(lifecycle_state: :disabled)
    on_another_trigger = create_policy(namespace: group, trigger_type: 'project.after_create')

    execute([policy.id, on_another_trigger.id, non_existing_record_id])

    expect(enqueued_args).to be_empty
  end
end
