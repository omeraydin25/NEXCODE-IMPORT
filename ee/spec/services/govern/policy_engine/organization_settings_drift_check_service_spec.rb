# frozen_string_literal: true

require 'spec_helper'

# Each group and batch job carries a deduplication lock, which has to be
# cleared between examples.
RSpec.describe Govern::PolicyEngine::OrganizationSettingsDriftCheckService, :clean_gitlab_redis_queues_metadata,
  feature_category: :security_policy_management do
  let(:drift_check_trigger) { 'project.scheduled_settings_drift_check' }
  let(:group_worker) { Govern::PolicyEngine::GroupSettingsDriftCheckWorker }
  let(:batch_worker) { Govern::PolicyEngine::ProjectBatchSettingsDriftCheckWorker }
  let(:govern_policy_id) { nil }

  include_context 'with the policy store experiment active'

  def create_policy(namespace: nil, trigger_type: drift_check_trigger, **attributes)
    traits = namespace ? [] : [:without_namespace]
    create(:govern_policy, *traits, namespace: namespace, organization: organization,
      trigger_type: trigger_type, mode: :enforce, **attributes)
  end

  def execute
    described_class.new(organization: organization, govern_policy_id: govern_policy_id).execute
  end

  def enqueued_args(worker)
    worker.jobs.map { |job| job['args'] }
  end

  before do
    stub_feature_flags(security_policies_v2: true)
  end

  describe 'an organization with group policies only' do
    let_it_be(:organization) { create(:organization) }
    let_it_be(:group) { create(:group, organization: organization) }
    let_it_be(:subgroup) { create(:group, parent: group) }
    let_it_be(:other_group) { create(:group, organization: organization) }

    it 'enqueues one group job per top-level group whose tree holds a policy, with its context, and no batch',
      :aggregate_failures do
      group_policy = create_policy(namespace: group)
      subgroup_policy = create_policy(namespace: subgroup)
      other_policy = create_policy(namespace: other_group)

      expect(execute).to be_success
      expect(enqueued_args(group_worker)).to contain_exactly(
        [organization.id, group.id, match_array([group_policy.id, subgroup_policy.id]), nil],
        [organization.id, other_group.id, [other_policy.id], nil]
      )
      expect(group_worker.jobs.pluck('meta.root_namespace'))
        .to contain_exactly(group.full_path, other_group.full_path)
      expect(enqueued_args(batch_worker)).to be_empty
    end

    it 'still fans out per group when an organization-wide policy exists but the organization has not opted in',
      :aggregate_failures do
      create_policy
      group_policy = create_policy(namespace: group)

      execute

      expect(enqueued_args(group_worker)).to contain_exactly([organization.id, group.id, [group_policy.id], nil])
      expect(enqueued_args(batch_worker)).to be_empty
    end

    it 'collects a group across policy pages' do
      stub_const("#{described_class}::POLICY_BATCH", 1)
      policies = [create_policy(namespace: group), create_policy(namespace: group)]

      execute

      expect(enqueued_args(group_worker))
        .to contain_exactly([organization.id, group.id, match_array(policies.map(&:id)), nil])
    end

    it 'stops at the policy store offset limit and logs how far it got', :aggregate_failures do
      stub_const("#{described_class}::POLICY_BATCH", 1)
      stub_const("#{described_class}::MAX_POLICY_OFFSET", 1)
      covered = [create_policy(namespace: group), create_policy(namespace: group)]
      create_policy(namespace: group)

      expect(Gitlab::AppJsonLogger).to receive(:warn).with(
        hash_including(
          Labkit::Fields::CLASS_NAME => described_class.name, Labkit::Fields::GL_ORGANIZATION_ID => organization.id,
          'trigger' => drift_check_trigger, 'covered_policies' => 2
        )
      )

      execute

      expect(enqueued_args(group_worker))
        .to contain_exactly([organization.id, group.id, match_array(covered.map(&:id)), nil])
    end

    it 'enqueues every group once across group batches' do
      stub_const("#{described_class}::GROUP_BATCH", 1)
      create_policy(namespace: group)
      create_policy(namespace: other_group)

      execute

      expect(enqueued_args(group_worker).pluck(1)).to contain_exactly(group.id, other_group.id)
    end

    # The store looks policies up by their exact trigger, so a policy on another
    # trigger never comes back for the drift check.
    it 'skips disabled policies, policies on other triggers, and policies whose namespace is not a group',
      :aggregate_failures do
      create_policy(namespace: group, lifecycle_state: :disabled)
      %w[project.before_settings_update project.after_create project.after_transfer deployment_requested]
        .each { |trigger_type| create_policy(namespace: group, trigger_type: trigger_type) }
      create_policy(namespace: create(:user_namespace, organization: organization))

      execute

      expect(enqueued_args(group_worker)).to be_empty
      expect(enqueued_args(batch_worker)).to be_empty
    end

    it 'stays inside its organization' do
      other_organization = create(:organization)
      create(:govern_policy, namespace: create(:group, organization: other_organization),
        organization: other_organization, trigger_type: drift_check_trigger)

      execute

      expect(enqueued_args(group_worker)).to be_empty
    end

    describe 'the targeted check of one policy' do
      let!(:policy) { create_policy(namespace: group) }
      let(:govern_policy_id) { policy.id }

      it 'enqueues only that policy, to its own group' do
        create_policy(namespace: group)
        create_policy(namespace: other_group)

        execute

        expect(enqueued_args(group_worker)).to contain_exactly([organization.id, group.id, [policy.id], policy.id])
      end
    end
  end

  describe 'an organization with an organization-wide policy' do
    let_it_be(:organization) { create(:organization) }
    let_it_be(:group) { create(:group, organization: organization) }
    let_it_be(:other_group) { create(:group, organization: organization) }
    let_it_be(:project) { create(:project, group: group) }
    let_it_be(:other_project) { create(:project, group: other_group) }
    let_it_be(:personal_project) { create(:project, namespace: create(:user_namespace, organization: organization)) }

    before do
      opt_organization_into_policy_store!(organization)
      opt_root_group_into_policy_store!(group)
    end

    it 'enqueues the project batches itself, each project once across policies and pages, and no group job',
      :aggregate_failures do
      stub_const("#{described_class}::POLICY_BATCH", 1)
      create_policy(namespace: group)
      create_policy

      expect(execute).to be_success
      expect(enqueued_args(batch_worker)).to contain_exactly(
        [organization.id, match_array([project.id, other_project.id, personal_project.id]), nil]
      )
      expect(enqueued_args(group_worker)).to be_empty
    end

    it 'returns the policies whose projects could not be listed because of a temporary error' do
      policy = create_policy
      resolver = instance_double(Govern::PolicyEngine::ScopedProjectsResolver)
      allow(Govern::PolicyEngine::ScopedProjectsResolver).to receive(:new).and_return(resolver)
      allow(resolver).to receive(:each_candidate_batch).and_raise(ActiveRecord::QueryCanceled, 'timeout')

      expect(execute.payload).to eq(failed_policy_ids: [policy.id])
    end

    it 'fans out per group again once the organization-wide policy is disabled', :aggregate_failures do
      create_policy(lifecycle_state: :disabled)
      group_policy = create_policy(namespace: group)

      execute

      expect(enqueued_args(batch_worker)).to be_empty
      expect(enqueued_args(group_worker)).to contain_exactly([organization.id, group.id, [group_policy.id], nil])
    end

    describe 'the targeted check of one policy' do
      let!(:policy) { create_policy }
      let(:govern_policy_id) { policy.id }

      it 'covers only that policy and passes it on, and a targeted group policy still goes to its group',
        :aggregate_failures do
        group_policy = create_policy(namespace: group)

        execute

        expect(enqueued_args(batch_worker)).to contain_exactly(
          [organization.id, match_array([project.id, other_project.id, personal_project.id]), policy.id]
        )
        expect(enqueued_args(group_worker)).to be_empty

        described_class.new(organization: organization, govern_policy_id: group_policy.id).execute

        expect(enqueued_args(group_worker))
          .to contain_exactly([organization.id, group.id, [group_policy.id], group_policy.id])
      end
    end
  end
end
