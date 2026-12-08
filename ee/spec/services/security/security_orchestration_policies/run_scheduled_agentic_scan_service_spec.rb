# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::SecurityOrchestrationPolicies::RunScheduledAgenticScanService,
  feature_category: :security_policy_management do
  let_it_be_with_refind(:group) { create(:group) }
  let_it_be_with_refind(:project) { create(:project, group: group) }

  let_it_be(:bl_flow_reference) { ::Ai::Catalog::FoundationalFlow::BL_SECURITY_FLOW_REFERENCE }
  let_it_be(:bl_flow) do
    create(:ai_catalog_flow, :public, :with_released_version, project: project,
      foundational_flow_reference: bl_flow_reference)
  end

  let_it_be(:service_account) do
    create(:service_account, composite_identity_enforced: true, provisioned_by_group: group, developer_of: project)
  end

  let_it_be(:parent_consumer) do
    create(:ai_catalog_item_consumer, group: group, item: bl_flow, service_account: service_account)
  end

  let_it_be_with_refind(:item_consumer) do
    create(:ai_catalog_item_consumer, project: project, item: bl_flow, parent_item_consumer: parent_consumer)
  end

  let_it_be(:autonomous_account) do
    create(:service_account, composite_identity_enforced: false, provisioned_by_project: project,
      developer_of: project)
  end

  let_it_be_with_refind(:policy_trigger) do
    create(:ai_flow_trigger, :autonomous, project: project, ai_catalog_item_consumer: item_consumer,
      event_types: [::Ai::FlowTrigger::EVENT_TYPES[:security_policy]], autonomous_service_account: autonomous_account)
  end

  let(:branch) { 'feature-branch' }
  let(:policy_name) { 'BL scheduled scan' }
  let(:actions) { [{ scan: 'business_logic' }] }
  let(:params) { { actions: actions, branch: branch, policy_name: policy_name } }

  let(:expected_prompt) do
    { source: 'scan_execution_policy', scan: 'business_logic', branch: branch, policy_name: policy_name }.to_json
  end

  let(:execute_result) { ServiceResponse.success }
  let(:execute_service) { instance_double(::Ai::Catalog::Flows::ExecuteService, execute: execute_result) }

  subject(:execute) do
    described_class.new(project: project, params: params).execute
  end

  before do
    stub_saas_features(gitlab_com_subscriptions: true)
    stub_licensed_features(business_logic: true, ai_features: true)
    project.root_ancestor.namespace_settings.update!(experiment_features_enabled: true)

    allow(::Ai::Catalog::Flows::ExecuteService).to receive(:new).and_return(execute_service)
    allow(::Gitlab::AppJsonLogger).to receive(:warn)
  end

  shared_examples 'skips without triggering a flow' do |reason|
    it "logs '#{reason}' and returns an empty result" do
      expect(::Ai::Catalog::Flows::ExecuteService).not_to receive(:new)
      expect(::Gitlab::AppJsonLogger).to receive(:warn).with(
        hash_including(
          Labkit::Fields::LOG_MESSAGE => "#{reason}; skipping",
          Labkit::Fields::GL_PROJECT_ID => project.id,
          'scan' => 'business_logic'
        )
      )

      expect(execute).to be_success
      expect(execute.payload[:triggered]).to be_empty
    end
  end

  it 'starts the flow as the autonomous account, with the policy trigger, branch and billing subject' do
    expect(::Ai::Catalog::Flows::ExecuteService).to receive(:new).with(
      project: project, current_user: autonomous_account,
      params: {
        item_consumer: item_consumer,
        service_account: autonomous_account,
        execute_workflow: true,
        event_type: 'sidekiq_worker',
        source_type: :flow_trigger,
        trigger_source: :scheduled,
        trigger_flow_trigger_id: policy_trigger.id,
        trigger_event_type: :security_policy,
        source_branch: branch,
        user_prompt: expected_prompt,
        workflow_attributes: { billing_subject: :service_account }
      }
    ).and_return(execute_service)

    expect(execute).to be_success
    expect(execute.payload[:triggered]).to eq([bl_flow_reference])
  end

  context 'when there are no actions' do
    let(:actions) { [] }

    it 'starts nothing' do
      expect(::Ai::Catalog::Flows::ExecuteService).not_to receive(:new)

      expect(execute.payload[:triggered]).to be_empty
    end
  end

  context 'when the agentic scan analyzer is not available' do
    before do
      stub_feature_flags(bl_security_analyzer: false)
    end

    it_behaves_like 'skips without triggering a flow', 'Agentic scan analyzer is not available for project'
  end

  context 'when the autonomous_service_account_execution feature flag is disabled' do
    before do
      stub_feature_flags(autonomous_service_account_execution: false)
      policy_trigger.destroy!
    end

    it_behaves_like 'skips without triggering a flow',
      'Autonomous service account execution is disabled for project'

    it 'provisions nothing' do
      expect { execute }.to not_change { User.service_accounts.count }.and not_change { Ai::FlowTrigger.count }
    end
  end

  context 'when the project has no matching flow consumer provisioned' do
    before do
      item_consumer.destroy!
    end

    it_behaves_like 'skips without triggering a flow', 'No foundational-flow consumer provisioned for agentic scan'
  end

  context 'when the policy lists the same agentic scan twice' do
    let(:actions) { [{ scan: 'business_logic' }, { scan: 'business_logic' }] }

    it 'starts one flow' do
      expect(::Ai::Catalog::Flows::ExecuteService).to receive(:new).once.and_return(execute_service)

      expect(execute.payload[:triggered]).to eq([bl_flow_reference])
    end
  end

  context 'when the policy trigger cannot be provisioned' do
    before do
      allow_next_instance_of(::Security::SecurityOrchestrationPolicies::ProvisionAgenticScanTriggerService) do |service|
        allow(service).to receive(:execute).and_return(
          ServiceResponse.error(message: 'Could not provision a policy trigger for agentic scan',
            payload: { error_message: 'Cannot be added as a member' })
        )
      end
    end

    it 'logs the refusal and does not start the flow' do
      expect(::Ai::Catalog::Flows::ExecuteService).not_to receive(:new)
      expect(::Gitlab::AppJsonLogger).to receive(:warn).with(
        hash_including(
          Labkit::Fields::LOG_MESSAGE => 'Could not provision a policy trigger for agentic scan; skipping',
          Labkit::Fields::ERROR_MESSAGE => 'Cannot be added as a member'
        )
      )

      expect(execute.payload[:triggered]).to be_empty
    end
  end

  context 'when the autonomous account is not a member of the project' do
    before do
      project.project_members.find_by(user: autonomous_account).destroy!
    end

    it_behaves_like 'skips without triggering a flow', 'Service account is not eligible for agentic scan'
  end

  context 'when the autonomous account holds a higher project role than the flow account' do
    before do
      project.member(autonomous_account).update!(access_level: Gitlab::Access::MAINTAINER)
    end

    it 'demotes it to the flow account role and starts the flow' do
      expect(execute.payload[:triggered]).to eq([bl_flow_reference])
      expect(project.member(autonomous_account).access_level).to eq(Gitlab::Access::DEVELOPER)
    end
  end

  context 'when the autonomous account was raised to Owner of the project' do
    before do
      project.member(autonomous_account).update!(access_level: Gitlab::Access::OWNER)
    end

    it 'demotes it to the flow account role and starts the flow' do
      expect(execute.payload[:triggered]).to eq([bl_flow_reference])
      expect(project.member(autonomous_account).access_level).to eq(Gitlab::Access::DEVELOPER)
    end
  end

  context 'when the autonomous account holds more access than the flow from outside the project' do
    before_all do
      group.add_maintainer(autonomous_account)
    end

    it_behaves_like 'skips without triggering a flow',
      'Service account holds more access than the flow, and could not be adjusted'
  end

  context 'when ExecuteService returns an error' do
    let(:execute_result) { ServiceResponse.error(message: 'Usage quota exceeded', reason: :usage_quota_exceeded) }

    it 'logs the error and does not report the flow as triggered' do
      expect(::Gitlab::AppJsonLogger).to receive(:warn).with(
        hash_including(
          Labkit::Fields::LOG_MESSAGE => 'Scheduled agentic scan failed to start; skipping',
          Labkit::Fields::ERROR_MESSAGE => 'Usage quota exceeded',
          Labkit::Fields::ERROR_TYPE => :usage_quota_exceeded
        )
      )

      expect(execute).to be_success
      expect(execute.payload[:triggered]).to be_empty
    end
  end
end
