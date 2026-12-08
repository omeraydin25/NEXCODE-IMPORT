# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::SecurityOrchestrationPolicies::ProvisionAgenticScanTriggerService,
  feature_category: :security_policy_management do
  include Ai::Catalog::TestHelpers

  let_it_be_with_refind(:group) { create(:group) }
  let_it_be_with_refind(:project) { create(:project, group: group) }

  let_it_be(:bl_flow) do
    create(:ai_catalog_flow, :public, :with_released_version, project: project,
      foundational_flow_reference: ::Ai::Catalog::FoundationalFlow::BL_SECURITY_FLOW_REFERENCE)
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

  let(:policy_name) { 'BL scheduled scan' }
  let(:params) { { item_consumer: item_consumer, scan: 'business_logic', policy_name: policy_name } }

  let(:policy_triggers) do
    Ai::FlowTrigger.for_projects(project.id).by_item_consumer_ids(item_consumer.id).triggered_on(:security_policy)
  end

  subject(:execute) { described_class.new(project: project, params: params).execute }

  shared_examples 'returns an error and provisions nothing' do |message|
    it "returns '#{message}'" do
      expect { execute }.to not_change { Ai::FlowTrigger.count }.and not_change { User.service_accounts.count }

      expect(execute).to be_error
      expect(execute.message).to eq(message)
    end
  end

  before do
    stub_saas_features(gitlab_com_subscriptions: true)
    stub_licensed_features(business_logic: true, ai_features: true)
    project.root_ancestor.namespace_settings.update!(experiment_features_enabled: true)
  end

  context 'when the project has an active policy trigger' do
    it 'returns it without provisioning another' do
      expect { execute }.not_to change { Ai::FlowTrigger.count }

      expect(execute).to be_success
      expect(execute.payload[:trigger]).to eq(policy_trigger)
    end
  end

  context 'when an older trigger of the item consumer listens for another event' do
    before do
      policy_trigger.destroy!
    end

    let!(:pipeline_hooks_trigger) do
      create(:ai_flow_trigger, :for_catalog_consumer, project: project, ai_catalog_item_consumer: item_consumer,
        event_types: [::Ai::FlowTrigger::EVENT_TYPES[:pipeline_hooks]])
    end

    let!(:newer_policy_trigger) do
      create(:ai_flow_trigger, :autonomous, project: project, ai_catalog_item_consumer: item_consumer,
        event_types: [::Ai::FlowTrigger::EVENT_TYPES[:security_policy]], autonomous_service_account: autonomous_account)
    end

    it 'returns the policy trigger' do
      expect(execute.payload[:trigger]).to eq(newer_policy_trigger)
    end
  end

  context 'when the active policy trigger has lost its service account' do
    before do
      policy_trigger.update_column(:autonomous_service_account_id, nil)
    end

    it_behaves_like 'returns an error and provisions nothing', 'No active policy trigger with its own service account'
  end

  context 'when the policy trigger is deactivated' do
    before do
      policy_trigger.update!(active: false)
    end

    it_behaves_like 'returns an error and provisions nothing', 'No active policy trigger with its own service account'
  end

  context 'when the project has no policy trigger yet' do
    before do
      enable_ai_catalog
      stub_stage_checks(project, foundational_flows: true)
      stub_licensed_features(business_logic: true, ai_catalog: true, ai_features: true)
      create(:ai_catalog_enabled_foundational_flow, :for_project, project: project, catalog_item: bl_flow)
      policy_trigger.destroy!
      allow(::Authn::ServiceAccounts).to receive(:creation_allowed_for_saas?).and_return(true)
    end

    it 'creates an active trigger with no schedule and its own account' do
      expect { execute }.to change { User.service_accounts.count }.by(1)
        .and change { policy_triggers.count }.from(0).to(1)
        .and not_change { Ai::FlowSchedule.count }

      trigger = policy_triggers.sole
      account = trigger.autonomous_service_account

      expect(execute.payload[:trigger]).to eq(trigger)
      expect(trigger).to have_attributes(active: true, user: nil, description: 'Scan execution policy',
        event_types: [::Ai::FlowTrigger::EVENT_TYPES[:security_policy]])
      expect(trigger.filter.to_h).not_to have_key('scheduled')
      expect(account).not_to be_composite_identity_enforced
      expect(project.member(account).access_level).to eq(Gitlab::Access::DEVELOPER)
    end

    it "gives the new account the flow account's role" do
      project.member(service_account).update!(access_level: Gitlab::Access::MAINTAINER)

      account = execute.payload[:trigger].autonomous_service_account

      expect(project.member(account).access_level).to eq(Gitlab::Access::MAINTAINER)
    end

    it 'refreshes the new account authorizations' do
      expect(::Users::RefreshAuthorizedProjectsService).to receive(:new)
        .with(an_object_having_attributes(service_account?: true, composite_identity_enforced: false),
          source: described_class.name)
        .and_call_original

      execute
    end

    it 'audits the account and the trigger' do
      allow(::Gitlab::Audit::Auditor).to receive(:audit).and_call_original
      expect(::Ai::Catalog::ItemConsumers::ServiceAccountProvisionedAuditor).to receive(:new).and_call_original

      execute

      expect(::Gitlab::Audit::Auditor).to have_received(:audit).with(
        hash_including(name: 'flow_trigger_created', target: policy_triggers.sole,
          message: "Flow trigger created for scheduled business_logic scans of policy '#{policy_name}'")
      )
    end

    it 'reuses the trigger and its account on the next call' do
      first = execute.payload[:trigger]

      expect { described_class.new(project: project, params: params).execute }
        .to not_change { User.service_accounts.count }.and not_change { policy_triggers.count }
      expect(described_class.new(project: project, params: params).execute.payload[:trigger]).to eq(first)
    end

    context 'when the admin bot cannot be found' do
      before do
        allow(::Users::Internal).to receive(:in_organization).with(project.organization).and_return(::Users::Internal)
        allow(::Users::Internal).to receive(:admin_bot).and_return(nil)
      end

      it_behaves_like 'returns an error and provisions nothing', 'Admin bot not found for the project organization'
    end

    context "when the flow's account has no role in the project" do
      before do
        allow(item_consumer).to receive(:active_service_account_access_level).with(project).and_return(nil)
      end

      it_behaves_like 'returns an error and provisions nothing',
        "The flow's service account is not a member of this project"
    end

    context 'when the top-level group is on a trial' do
      before do
        allow(project.root_ancestor).to receive(:trial_active?).and_return(true)
      end

      it_behaves_like 'returns an error and provisions nothing', 'Cannot provision a service account during a trial'
    end

    context 'when the flow cannot run in the project' do
      before do
        project.enabled_foundational_flow_records.delete_all(:delete_all)
      end

      it_behaves_like 'returns an error and provisions nothing', 'The flow cannot run in this project'
    end

    context 'when provisioning the account is refused' do
      before do
        allow_next_instance_of(::Ai::FlowTriggers::ProvisionAutonomousServiceAccountService) do |service|
          allow(service).to receive(:execute).and_return(
            ServiceResponse.error(
              message: 'Cannot be added as a member',
              reason: ::Ai::FlowTriggers::ProvisionAutonomousServiceAccountService::ERROR_REASON_NOT_PROVISIONED
            )
          )
        end
      end

      it_behaves_like 'returns an error and provisions nothing', 'Could not provision a policy trigger for agentic scan'

      it 'reports the refusal' do
        expect(execute.payload[:error_message]).to eq('Cannot be added as a member')
      end
    end

    context 'when the trigger is invalid after the account is created' do
      before do
        allow_next_instance_of(::Ai::FlowTrigger) do |trigger|
          allow(trigger).to receive(:valid?).and_return(false)
        end
      end

      it_behaves_like 'returns an error and provisions nothing', 'Could not provision a policy trigger for agentic scan'
    end

    context 'when another scan creates the trigger while this one waits for the lock' do
      let(:other_trigger) do
        create(:ai_flow_trigger, :autonomous, project: project, ai_catalog_item_consumer: item_consumer,
          event_types: [::Ai::FlowTrigger::EVENT_TYPES[:security_policy]],
          autonomous_service_account: autonomous_account)
      end

      before do
        allow_next_instance_of(described_class) do |service|
          allow(service).to receive(:in_lock).and_wrap_original do |original, *args, **kwargs, &block|
            other_trigger
            original.call(*args, **kwargs, &block)
          end
        end
      end

      it 'returns that trigger without provisioning another' do
        expect { execute }.to not_change { User.service_accounts.count }

        expect(execute.payload[:trigger]).to eq(other_trigger)
        expect(policy_triggers.count).to eq(1)
      end
    end

    context 'when another scan holds the provisioning lock' do
      before do
        allow_next_instance_of(described_class) do |service|
          allow(service).to receive(:in_lock).and_raise(::Gitlab::ExclusiveLeaseHelpers::FailedToObtainLockError)
        end
      end

      it_behaves_like 'returns an error and provisions nothing',
        'Could not obtain the lock to provision a policy trigger'
    end
  end
end
