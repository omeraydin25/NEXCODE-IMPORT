# frozen_string_literal: true

require 'spec_helper'

# Each batch job carries a deduplication lock, which has to be cleared
# between examples.
RSpec.describe Govern::PolicyEngine::SettingsDriftCheckScheduler, :clean_gitlab_redis_queues_metadata,
  feature_category: :security_policy_management do
  let_it_be(:group) { create(:group) }
  let_it_be(:subgroup) { create(:group, parent: group) }
  let_it_be(:project) { create(:project, group: group) }
  let_it_be(:subgroup_project) { create(:project, group: subgroup) }
  let_it_be(:personal_project) do
    create(:project, namespace: create(:user_namespace, organization_id: group.organization_id))
  end

  # A fresh record per example: the organization caches its settings, and a
  # let_it_be record would hand every example the same object.
  let(:organization) { ::Organizations::Organization.find(group.organization_id) }
  let(:drift_check_trigger) { 'project.scheduled_settings_drift_check' }
  let(:batch_worker) { Govern::PolicyEngine::ProjectBatchSettingsDriftCheckWorker }
  let(:govern_policy_id) { nil }

  let(:policy) { create_policy(namespace: group) }

  subject(:scheduler) { new_scheduler }

  include_context 'with the policy store experiment active'

  def create_policy(namespace: nil, **attributes)
    traits = namespace ? [] : [:without_namespace]
    create(:govern_policy, *traits, namespace: namespace, organization: organization,
      trigger_type: drift_check_trigger, mode: :enforce, **attributes)
  end

  def stored(*policies)
    ::Gitlab::PolicyStore.list(organization_id: organization.id, ids: policies.map(&:id)).items
  end

  def schedule(*policies, with: scheduler)
    with.schedule(stored(*policies))
    with.flush
  end

  # @note The opt-in of a container is read once per scheduler.
  def new_scheduler
    described_class.new(organization: organization, govern_policy_id: govern_policy_id)
  end

  def enqueued_args
    batch_worker.jobs.map { |job| job['args'] }
  end

  before do
    opt_organization_into_policy_store!(organization)
    opt_root_group_into_policy_store!(group)
  end

  it 'enqueues the projects the policies cover once, however many policies name them, in one batch' do
    schedule(policy, create_policy(namespace: subgroup), create_policy)

    expect(enqueued_args).to contain_exactly(
      [organization.id, match_array([project.id, subgroup_project.id, personal_project.id]), nil]
    )
  end

  it 'remembers the projects across schedule calls' do
    scheduler.schedule(stored(policy))
    scheduler.schedule(stored(create_policy(namespace: subgroup)))
    scheduler.flush

    expect(enqueued_args).to contain_exactly([organization.id, match_array([project.id, subgroup_project.id]), nil])
  end

  it 'fills each batch before enqueuing it and flushes the rest', :aggregate_failures do
    stub_const("#{described_class}::PROJECT_BATCH", 2)
    projects = [project, subgroup_project, create(:project, group: subgroup)]

    schedule(policy)

    expect(enqueued_args.map { |args| args[1].size }).to contain_exactly(2, 1)
    expect(enqueued_args.flat_map { |args| args[1] }).to match_array(projects.map(&:id))
  end

  context 'with a targeted policy' do
    let(:govern_policy_id) { policy.id }

    it 'passes it on to the batch jobs' do
      schedule(policy)

      expect(enqueued_args)
        .to contain_exactly([organization.id, match_array([project.id, subgroup_project.id]), policy.id])
    end
  end

  it 'lets a failed enqueue propagate untracked, so the caller retries', :aggregate_failures do
    allow(batch_worker).to receive(:perform_async).and_raise(Redis::CannotConnectError)

    expect(Gitlab::ErrorTracking).not_to receive(:track_exception)
    expect { schedule(policy) }.to raise_error(Redis::CannotConnectError)
  end

  describe 'opt-in' do
    it 'enqueues nothing unless the experiment is available and the root group opted in', :aggregate_failures do
      stub_application_setting(policy_store_experiment_enabled: false)
      schedule(policy, with: new_scheduler)
      expect(enqueued_args).to be_empty

      stub_application_setting(policy_store_experiment_enabled: true)
      stub_feature_flags(security_policies_v2: false)
      schedule(policy, with: new_scheduler)
      expect(enqueued_args).to be_empty

      stub_feature_flags(security_policies_v2: true)
      ::NamespaceSetting.find_by!(namespace_id: group.id).update!(policy_store_experiment_enabled: false)
      schedule(policy, with: new_scheduler)
      expect(enqueued_args).to be_empty

      opt_root_group_into_policy_store!(group)
      schedule(policy, with: new_scheduler)
      expect(enqueued_args).to contain_exactly([organization.id, match_array([project.id, subgroup_project.id]), nil])
    end

    it 'checks an organization-wide policy against the organization, not a root group' do
      ::Organizations::OrganizationSetting.for(organization.id).update!(policy_store_experiment_enabled: false)

      schedule(create_policy)

      expect(enqueued_args).to be_empty
    end

    it 'skips a policy whose namespace is not a group, and does not count it as attempted', :aggregate_failures do
      schedule(create_policy(namespace: create(:user_namespace, organization: organization)))

      expect(enqueued_args).to be_empty
      expect(scheduler.attempted_count).to eq(0)
    end
  end

  context 'when resolving a policy scope fails' do
    let(:resolver) { instance_double(Govern::PolicyEngine::ScopedProjectsResolver) }

    before do
      allow(Govern::PolicyEngine::ScopedProjectsResolver).to receive(:new).and_call_original
      allow(Govern::PolicyEngine::ScopedProjectsResolver).to receive(:new)
        .with(have_attributes(id: policy.id)).and_return(resolver)
    end

    it 'leaves a policy whose scope times out for a retry, with none of its projects, and schedules the next',
      :aggregate_failures do
      subgroup_policy = create_policy(namespace: subgroup)
      allow(resolver).to receive(:each_candidate_batch) do |&block|
        block.call(Project.id_in(project.id))
        raise ActiveRecord::QueryCanceled, 'timeout'
      end

      expect(Gitlab::ErrorTracking).not_to receive(:track_exception)
      schedule(policy, subgroup_policy)

      expect(scheduler.failed_policy_ids).to contain_exactly(policy.id)
      expect(scheduler.last_error).to be_a(ActiveRecord::QueryCanceled)
      expect(scheduler.attempted_count).to eq(2)
      expect(enqueued_args).to contain_exactly([organization.id, [subgroup_project.id], nil])
    end

    it 'tracks any other error in the scope of one policy without a retry, and schedules the next',
      :aggregate_failures do
      subgroup_policy = create_policy(namespace: subgroup)
      error = NoMethodError.new('broken')
      allow(resolver).to receive(:each_candidate_batch).and_raise(error)

      expect(Gitlab::ErrorTracking).to receive(:track_exception).with(error, govern_policy_id: policy.id)
      schedule(policy, subgroup_policy)

      expect(scheduler.failed_policy_ids).to be_empty
      expect(enqueued_args).to contain_exactly([organization.id, [subgroup_project.id], nil])
    end
  end
end
