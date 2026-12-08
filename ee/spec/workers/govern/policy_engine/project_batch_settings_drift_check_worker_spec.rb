# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Govern::PolicyEngine::ProjectBatchSettingsDriftCheckWorker,
  feature_category: :security_policy_management do
  let_it_be(:group) { create(:group) }
  let_it_be(:project) { create(:project, group: group) }
  let_it_be(:other_project) { create(:project, group: group) }

  let(:organization) { project.organization }
  let(:engine_unavailable) { Govern::PolicyEngine::EvaluationErrorHandling::EngineUnavailableError }
  let(:job_args) { [organization.id, [project.id]] }
  let!(:policy) do
    create(:govern_policy, :without_namespace, organization: organization,
      trigger_type: 'project.scheduled_settings_drift_check')
  end

  subject(:worker) { described_class.new }

  include_context 'with the policy store experiment active'
  include_context 'with a stand-in policy engine'

  before do
    opt_organization_into_policy_store!(organization)
  end

  def fail_engine_for(failing_project)
    allow(engine).to receive(:evaluate).with(hash_including(resource: end_with("/projects/#{failing_project.id}")))
      .and_raise(RuntimeError, 'connection refused')
  end

  it_behaves_like 'an idempotent worker'

  it 'evaluates the projects of the batch and enqueues nothing when none failed', :aggregate_failures do
    worker.perform(organization.id, [project.id, other_project.id])

    expect(engine).to have_received(:evaluate).twice
    expect(described_class.jobs).to be_empty
  end

  it 'evaluates nothing without the license feature, with the drift check flag off or for an unknown organization' do
    worker.perform(non_existing_record_id, [project.id])

    stub_feature_flags(policy_store_settings_drift_check: false)
    worker.perform(organization.id, [project.id])

    stub_feature_flags(policy_store_settings_drift_check: true)
    stub_licensed_features(security_orchestration_policies: false)
    worker.perform(organization.id, [project.id])

    expect(engine).not_to have_received(:evaluate)
  end

  it 'fails the job when every project hit an engine fault, so Sidekiq retries it' do
    fail_engine_for(project)

    expect { worker.perform(organization.id, [project.id]) }.to raise_error(engine_unavailable)
  end

  it 'retries only the projects that hit an engine fault, in a later job', :aggregate_failures do
    fail_engine_for(project)

    expect { worker.perform(organization.id, [project.id, other_project.id], policy.id) }.not_to raise_error
    expect(described_class.jobs.pluck('args')).to contain_exactly([organization.id, [project.id], policy.id])
    expect(described_class.jobs.first['at']).to be_present
  end
end
