# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Govern::PolicyEngine::ProjectBatchSettingsDriftCheckService,
  feature_category: :security_policy_management do
  let_it_be(:group) { create(:group) }
  let_it_be(:project) { create(:project, group: group) }
  let_it_be(:other_project) { create(:project, group: group) }

  # A fresh record per example: the organization caches its settings.
  let(:organization) { ::Organizations::Organization.find(project.organization_id) }
  let(:drift_check_trigger) { 'project.scheduled_settings_drift_check' }
  let(:project_scope) { { 'projects' => { 'including' => [{ 'id' => project.id }] } } }
  let(:policy_store_unavailable) { Govern::PolicyEngine::EvaluationErrorHandling::PolicyStoreUnavailableError }
  let!(:policy) do
    create(:govern_policy, :without_namespace, organization: organization,
      trigger_type: drift_check_trigger, mode: :enforce, policy_scope: project_scope)
  end

  let!(:other_policy) do
    create(:govern_policy, :without_namespace, organization: organization,
      trigger_type: drift_check_trigger, mode: :audit, policy_scope: project_scope)
  end

  include_context 'with the policy store experiment active'
  include_context 'with a stand-in policy engine'

  before do
    opt_organization_into_policy_store!(organization)
  end

  def execute(project_ids, govern_policy_id = nil)
    described_class.new(
      organization: organization, project_ids: project_ids, govern_policy_id: govern_policy_id
    ).execute
  end

  def recorded_policy_ids(for_project = project)
    Govern::PolicyEvaluation.for_projects(for_project.id).pluck(:govern_policy_id)
  end

  def enforced_policy_ids
    Govern::PolicyEnforcement.pluck(:govern_policy_id)
  end

  it 'evaluates each project once as the organization admin bot, acting on every drift-check policy',
    :aggregate_failures do
    response = execute([project.id, other_project.id])

    expect(response.payload).to eq(failed_project_ids: [], project_count: 2)
    [project, other_project].each do |evaluated|
      expect(engine).to have_received(:evaluate).with(hash_including(
        trigger: drift_check_trigger,
        resource: end_with("/projects/#{evaluated.id}"),
        principal: "users/#{Users::Internal.in_organization(organization.id).admin_bot.id}"
      )).once
      expect(recorded_policy_ids(evaluated)).to contain_exactly(policy.id, other_policy.id)
    end
    expect(enforced_policy_ids).to match_array([policy.id, other_policy.id] * 2)
  end

  it 'acts only for the targeted policy while the engine still records every policy', :aggregate_failures do
    execute([project.id], policy.id)

    expect(recorded_policy_ids).to contain_exactly(policy.id, other_policy.id)
    expect(enforced_policy_ids).to contain_exactly(policy.id)
  end

  it 'logs the evaluation' do
    expect(Gitlab::AppJsonLogger).to receive(:info).with({
      Labkit::Fields::CLASS_NAME => described_class.name,
      'event' => 'govern_scan_evaluation',
      'feature_category' => :security_policy_management,
      'trigger' => drift_check_trigger,
      'govern_policy_id' => policy.id,
      Labkit::Fields::GL_PROJECT_ID => project.id,
      'verdict' => :allow,
      'decisions_count' => 2
    })

    execute([project.id], policy.id)
  end

  it 'skips a project that no opted-in policy applies to', :aggregate_failures do
    ::Organizations::OrganizationSetting.for(organization.id).update!(policy_store_experiment_enabled: false)

    expect(execute([project.id]).payload).to eq(failed_project_ids: [], project_count: 1)
    expect(engine).not_to have_received(:evaluate)
  end

  it 'evaluates only the projects of the organization', :aggregate_failures do
    foreign_project = create(:project, organization: create(:organization))

    response = execute([non_existing_record_id, foreign_project.id])

    expect(response.payload).to eq(failed_project_ids: [], project_count: 0)
    expect(engine).not_to have_received(:evaluate)
  end

  describe 'failures' do
    it 'evaluates the rest of the batch and reports the project that hit an engine fault', :aggregate_failures do
      allow(engine).to receive(:evaluate).with(hash_including(resource: end_with("/projects/#{project.id}")))
        .and_raise(RuntimeError, 'connection refused')

      response = execute([project.id, other_project.id])

      expect(response.payload).to eq(failed_project_ids: [project.id], project_count: 2)
      expect(recorded_policy_ids).to be_empty
      expect(recorded_policy_ids(other_project)).to contain_exactly(policy.id, other_policy.id)
    end

    it 'reports the project that hit a database fault and evaluates the rest', :aggregate_failures do
      allow(Gitlab::PolicyStore).to receive(:record_evaluation).and_call_original
      allow(Gitlab::PolicyStore).to receive(:record_evaluation).with(hash_including(project_id: project.id))
        .and_raise(ActiveRecord::QueryCanceled, 'statement timeout')

      expect(Gitlab::ErrorTracking).not_to receive(:track_exception)
      expect(execute([project.id, other_project.id]).payload).to eq(failed_project_ids: [project.id], project_count: 2)
      expect(recorded_policy_ids(other_project)).to contain_exactly(policy.id, other_policy.id)
    end

    it 'fails once for the batch when the policy store fails, so the job is retried', :aggregate_failures do
      allow(Gitlab::PolicyStore).to receive(:list).and_raise(Gitlab::PolicyStore::Error, 'store down')

      expect(Gitlab::ErrorTracking).to receive(:track_exception)
        .with(an_instance_of(Gitlab::PolicyStore::Error), organization_id: organization.id, govern_policy_id: nil)
        .once
      expect { execute([project.id, other_project.id]) }.to raise_error(policy_store_unavailable, 'store down')
      expect(engine).not_to have_received(:evaluate)
    end

    it 'lets a database fault during the read through untracked, so the job is retried', :aggregate_failures do
      allow(Gitlab::PolicyStore).to receive(:list).and_raise(ActiveRecord::Deadlocked, 'deadlock detected')

      expect(Gitlab::ErrorTracking).not_to receive(:track_exception)
      expect { execute([project.id, other_project.id]) }.to raise_error(ActiveRecord::Deadlocked)
      expect(engine).not_to have_received(:evaluate)
    end

    it 'evaluates nothing and logs the batch when it has too many policies, since a retry would fail the same way',
      :aggregate_failures do
      stub_const('Govern::PolicyEngine::PolicySet::EVALUATION_LIMIT', 1)
      stub_const('Gitlab::PolicyStore::Ports::PolicyRepository::MAX_OFFSET', 0)

      expect(Gitlab::ErrorTracking).to receive(:track_exception)
        .with(an_instance_of(Govern::PolicyEngine::PolicySet::TooManyPolicies), anything).once
      expect(Gitlab::AppJsonLogger).to receive(:error).with({
        Labkit::Fields::CLASS_NAME => described_class.name,
        'event' => 'govern_drift_check_batch_not_evaluated',
        'feature_category' => :security_policy_management,
        'trigger' => drift_check_trigger,
        'govern_policy_id' => nil,
        Labkit::Fields::GL_ORGANIZATION_ID => organization.id,
        'project_count' => 2
      })
      expect(execute([project.id, other_project.id]).payload).to eq(failed_project_ids: [], project_count: 2)
      expect(engine).not_to have_received(:evaluate)
    end

    it 'does not ask for a retry when reading the policies hits an unexpected error', :aggregate_failures do
      allow(Gitlab::PolicyStore).to receive(:list).and_raise(NoMethodError, 'undefined method')

      expect(Gitlab::ErrorTracking).to receive(:track_exception).with(an_instance_of(NoMethodError), anything).once
      expect(Gitlab::AppJsonLogger).to receive(:error).with(hash_including('project_count' => 1))
      expect(execute([project.id]).payload).to eq(failed_project_ids: [], project_count: 1)
    end

    it 'records nothing for a project the engine rejects and moves on to the next', :aggregate_failures do
      allow(engine).to receive(:evaluate).with(hash_including(resource: end_with("/projects/#{project.id}")))
        .and_raise(ArgumentError, 'context exceeds 1 MiB')

      response = execute([project.id, other_project.id])

      expect(response.payload).to eq(failed_project_ids: [], project_count: 2)
      expect(recorded_policy_ids).to be_empty
      expect(recorded_policy_ids(other_project)).to contain_exactly(policy.id, other_policy.id)
    end

    it 'tracks any other error of one project and finishes the batch, since a retry would fail the same way',
      :aggregate_failures do
      allow(engine).to receive(:evaluate).with(hash_including(resource: end_with("/projects/#{project.id}")))
        .and_raise(StandardError, 'boom')

      expect(Gitlab::ErrorTracking).to receive(:track_exception)
        .with(an_instance_of(StandardError), govern_policy_id: nil, subject_id: project.id)
      expect(execute([project.id, other_project.id]).payload).to include(failed_project_ids: [])
      expect(recorded_policy_ids(other_project)).to contain_exactly(policy.id, other_policy.id)
    end
  end
end
