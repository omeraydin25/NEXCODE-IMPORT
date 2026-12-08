# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::SecurityOrchestrationPolicies::PolicyStore::CreateService, :policy_store,
  feature_category: :security_policy_management do
  include_context 'with policy store service authorization'
  include_context 'with the policy store experiment active'

  let(:params) do
    {
      name: 'My approval policy',
      trigger_type: 'deployment_requested',
      rules: [{ 'type' => 'custom', 'value' => 'package governance' }],
      actions: [{ 'type' => 'require_approval' }],
      mode: 'audit'
    }
  end

  subject(:service) { described_class.new(container: container, current_user: current_user, params: params) }

  describe '#initialize' do
    it 'requires params, which the base class defaults' do
      expect { described_class.new(container: container, current_user: current_user) }
        .to raise_error(ArgumentError, /missing keyword: :params/)
    end
  end

  describe '#execute' do
    it 'returns the created policy as a store value object', :aggregate_failures do
      result = service.execute

      expect(result).to be_success
      expect(result.payload[:policy]).to be_a(Gitlab::PolicyStore::Policy)
      expect(result.payload[:policy]).to have_attributes(
        organization_id: organization.id,
        namespace_id: nil,
        name: 'My approval policy',
        trigger_type: 'deployment_requested',
        actions: [{ 'type' => 'require_approval' }],
        mode: 'audit'
      )
    end

    it 'stores each rule with the rego the store compiled for it' do
      result = service.execute

      expect(result.payload[:policy].rules).to eq(
        [{ 'type' => 'custom', 'value' => 'package governance', 'rego' => 'package governance' }]
      )
    end

    it 'adds the policy to the store' do
      expect { service.execute }
        .to change { Gitlab::PolicyStore.list(organization_id: organization.id).size }.by(1)
    end

    context 'with a rule the store cannot compile' do
      let(:params) do
        { name: 'Uncompilable', trigger_type: 'deployment_requested',
          rules: [{ 'type' => 'invalid_type' }] }
      end

      it 'returns an invalid error naming the rule', :aggregate_failures do
        result = service.execute

        expect(result).to be_error
        expect(result.reason).to eq(:invalid)
        expect(result.message).to include('rule 0: unsupported rule type')
      end

      it 'does not add a policy to the store' do
        expect { service.execute }
          .not_to change { Gitlab::PolicyStore.list(organization_id: organization.id).size }
      end
    end

    context 'when the engine fails while validating' do
      let(:params) do
        { name: 'Engine fault', trigger_type: 'deployment_requested',
          rules: [{ 'type' => 'environment', 'value' => { 'tiers' => ['production'] } }] }
      end

      before do
        allow(Gitlab::PolicyStore).to receive(:create)
          .and_raise(Gitlab::PolicyStore::EngineError, 'rules[0] could not be validated')
      end

      it 'returns an engine error and tracks it, rather than calling the policy invalid', :aggregate_failures do
        expect(::Gitlab::ErrorTracking).to receive(:track_exception)
          .with(an_instance_of(Gitlab::PolicyStore::EngineError), organization_id: organization.id)

        result = service.execute

        expect(result).to be_error
        expect(result.reason).to eq(:engine_error)
        expect(result.message).to eq('rules[0] could not be validated')
      end
    end

    describe 'scheduling the settings drift check of a new policy', :clean_gitlab_redis_queues_metadata do
      let(:worker) { Govern::PolicyEngine::OrganizationSettingsDriftCheckWorker }
      let(:params) { { name: 'Drift policy', trigger_type: 'project.scheduled_settings_drift_check' } }

      def create_policy_with(overrides)
        described_class.new(container: container, current_user: current_user, params: params.merge(overrides)).execute
      end

      it 'enqueues a targeted run for the new policy, but not for a disabled one or one on another trigger' do
        result = service.execute
        create_policy_with(name: 'Disabled', lifecycle_state: 'disabled')
        create_policy_with(name: 'Deploy', trigger_type: 'deployment_requested')

        expect(worker.jobs.pluck('args')).to match_array([[organization.id, result.payload[:policy].id]])
      end

      it 'starts no run while the feature flag is disabled for the organization' do
        stub_feature_flags(policy_store_settings_drift_check: false)

        service.execute

        expect(worker.jobs).to be_empty
      end
    end

    context 'with only the required attributes' do
      let(:params) { { name: 'Minimal policy', trigger_type: 'deployment_requested' } }

      it 'leaves the store to apply the default values' do
        result = service.execute

        expect(result.payload[:policy]).to have_attributes(
          version: 1,
          rules: [],
          actions: [],
          mode: 'warn',
          lifecycle_state: 'active'
        )
      end
    end

    context 'with a policy scope' do
      let(:params) do
        { name: 'Framework 5 only', trigger_type: 'deployment_requested',
          policy_scope: { compliance_frameworks: [{ id: 5 }] } }
      end

      it 'compiles scope_rego from the policy scope' do
        result = service.execute

        expect(result.payload[:policy].scope_rego).to include('package gitlab.scope')
      end
    end

    context 'with Rego authored directly' do
      let(:params) do
        { name: 'Hand-written scope', trigger_type: 'deployment_requested',
          scope_rego: "package gitlab.scope\n\napplies := true\n" }
      end

      it 'keeps the authored Rego and stores no structured scope' do
        result = service.execute

        expect(result.payload[:policy]).to have_attributes(
          scope_rego: "package gitlab.scope\n\napplies := true\n",
          policy_scope: nil
        )
      end
    end

    context 'with both a policy scope and Rego' do
      let(:params) do
        { name: 'Two scopes', trigger_type: 'deployment_requested',
          policy_scope: { compliance_frameworks: [{ id: 5 }] },
          scope_rego: "package gitlab.scope\n\napplies := true\n" }
      end

      it 'returns an invalid error', :aggregate_failures do
        result = service.execute

        expect(result).to be_error
        expect(result.reason).to eq(:invalid)
        expect(result.message).to eq('Only one of policy_scope or scope_rego can be provided')
      end

      it 'does not add a policy to the store' do
        expect { service.execute }
          .not_to change { Gitlab::PolicyStore.list(organization_id: organization.id).size }
      end

      # The store accepts either key form, so a string-keyed conflict has to be caught
      # here too. Left uncaught it reads as an absent policy_scope, and the store then
      # discards it in favour of the Rego instead of reporting the conflict.
      context 'when the keys arrive as strings' do
        let(:params) do
          { 'name' => 'Two scopes', 'trigger_type' => 'deployment_requested',
            'policy_scope' => { 'compliance_frameworks' => [{ 'id' => 5 }] },
            'scope_rego' => "package gitlab.scope\n\napplies := true\n" }
        end

        it 'returns the same invalid error', :aggregate_failures do
          result = service.execute

          expect(result).to be_error
          expect(result.reason).to eq(:invalid)
          expect(result.message).to eq('Only one of policy_scope or scope_rego can be provided')
        end
      end
    end

    context 'when the keys arrive as strings' do
      let(:params) { { 'name' => 'String keyed policy', 'trigger_type' => 'deployment_requested' } }

      it 'reads them as attributes rather than as missing ones', :aggregate_failures do
        result = service.execute

        expect(result).to be_success
        expect(result.payload[:policy].name).to eq('String keyed policy')
      end
    end

    context 'when a required attribute is missing' do
      let(:params) { { trigger_type: 'deployment_requested' } }

      it 'returns an invalid error', :aggregate_failures do
        result = service.execute

        expect(result).to be_error
        expect(result.reason).to eq(:invalid)
        expect(result.message).to include('name')
      end

      it 'does not add a policy to the store' do
        expect { service.execute }
          .not_to change { Gitlab::PolicyStore.list(organization_id: organization.id).size }
      end
    end

    context 'with an invalid mode' do
      let(:params) { { name: 'Invalid mode policy', trigger_type: 'deployment_requested', mode: 'block' } }

      it 'returns an invalid error', :aggregate_failures do
        result = service.execute

        expect(result).to be_error
        expect(result.reason).to eq(:invalid)
        expect(result.message).to eq('mode must be one of: audit, warn, enforce (got "block")')
      end

      it 'does not add a policy to the store' do
        expect { service.execute }
          .not_to change { Gitlab::PolicyStore.list(organization_id: organization.id).size }
      end
    end

    context 'on GitLab.com outside the default organization', :saas_policy_store_default_organization_isolation do
      it 'creates an organization-wide policy', :aggregate_failures do
        result = service.execute

        expect(result).to be_success
        expect(result.payload[:policy]).to have_attributes(organization_id: organization.id, namespace_id: nil)
      end
    end

    context 'when the organization is the default one' do
      include_context 'with the default organization as the policy store container'

      context 'on GitLab.com', :saas_policy_store_default_organization_isolation do
        it 'refuses an organization-wide policy', :aggregate_failures do
          result = service.execute

          expect(result).to be_error
          expect(result.reason).to eq(:unprocessable)
          expect(Gitlab::PolicyStore.list(organization_id: default_organization.id).items).to be_empty
        end

        context 'with a group container' do
          let(:container) { default_organization_group }
          let(:params) { super().merge(trigger_type: 'project.before_settings_update') }

          it 'creates the policy for the group', :aggregate_failures do
            result = service.execute

            expect(result).to be_success
            expect(result.payload[:policy]).to have_attributes(organization_id: default_organization.id,
              namespace_id: default_organization_group.id)
          end
        end
      end

      context 'on a self-managed instance' do
        it 'creates an organization-wide policy', :aggregate_failures do
          result = service.execute

          expect(result).to be_success
          expect(result.payload[:policy]).to have_attributes(organization_id: default_organization.id,
            namespace_id: nil)
        end
      end
    end

    it_behaves_like 'a service that requires policy authorization', :create_govern_policy

    it 'returns a value object that matches the row it wrote', :aggregate_failures do
      result = service.execute

      expect(result).to be_success
      expect(result.payload[:policy]).to eq(Gitlab::PolicyStore.find(result.payload[:policy].id))
      expect(Govern::Policy.find(result.payload[:policy].id).name).to eq('My approval policy')
    end

    context 'when the name exceeds the limit' do
      let(:params) { super().merge(name: 'a' * 256) }

      it 'surfaces the port message rather than the model phrasing', :aggregate_failures do
        result = service.execute

        expect(result).to be_error
        expect(result.message).to eq('name exceeds maximum length of 255 characters')
      end
    end

    it_behaves_like 'a service gated by the policy store experiment', :create
  end

  context 'with a project container' do
    include_context 'with policy store group containers'

    let_it_be(:project) { create(:project, group: group, organization: organization) }

    let(:container) { project }
    let(:current_user) { create(:user, owner_of: project) }

    it 'refuses to create a policy', :aggregate_failures do
      result = service.execute

      expect(result).to be_error
      expect(result.reason).to eq(:forbidden)
    end

    context 'when the user holds the create ability on the project' do
      before do
        allow(Ability).to receive(:allowed?).and_call_original
        allow(Ability).to receive(:allowed?).with(current_user, :create_govern_policy, project).and_return(true)
      end

      it 'refuses, because a project owns no policies', :aggregate_failures do
        result = service.execute

        expect(result).to be_error
        expect(result.reason).to eq(:forbidden)
      end
    end
  end

  context 'with a group container' do
    include_context 'with policy store group containers'

    let(:container) { group }
    let(:current_user) { group_owner }
    let(:params) { super().merge(trigger_type: 'project.before_settings_update') }

    it "stamps the policy with the group's namespace", :aggregate_failures do
      result = service.execute

      expect(result).to be_success
      expect(result.payload[:policy]).to have_attributes(
        organization_id: organization.id,
        namespace_id: group.id
      )
    end

    it 'is forbidden for an organization member who holds no group ability' do
      result = described_class.new(container: group, current_user: non_owner, params: params).execute

      expect(result).to be_error
      expect(result.reason).to eq(:forbidden)
    end

    it 'is allowed for the organization owner, who supervises every group of the organization' do
      result = described_class.new(container: group, current_user: owner, params: params).execute

      expect(result).to be_success
    end

    context 'when the per-trigger limit of active policies applies' do
      let_it_be(:subgroup) { create(:group, parent: group, organization: organization) }

      before do
        stub_const('Gitlab::PolicyStore::Ports::PolicyRepository::MAX_ACTIVE_POLICIES_PER_TRIGGER', 2)
        create_policy(
          organization_id: organization.id, name: 'Organization policy', trigger_type: params[:trigger_type]
        )
      end

      it "counts a descendant's policies, which an evaluation combines with the group's", :aggregate_failures do
        create_policy(
          organization_id: organization.id, namespace_id: subgroup.id, name: 'Subgroup policy',
          trigger_type: params[:trigger_type]
        )

        result = service.execute

        expect(result).to be_error
        expect(result.reason).to eq(:invalid)
        expect(result.message).to eq(
          "trigger_type #{params[:trigger_type]} already has the maximum of 2 active policies " \
            "in this policy's hierarchy"
        )
      end

      it 'ignores the policies of a group outside the hierarchy' do
        create_policy(
          organization_id: organization.id, namespace_id: other_group.id, name: 'Other group policy',
          trigger_type: params[:trigger_type]
        )

        expect(service.execute).to be_success
      end
    end

    context 'with a deployment trigger' do
      let(:params) { super().merge(trigger_type: 'deployment_requested') }

      it 'returns an invalid error', :aggregate_failures do
        result = service.execute

        expect(result).to be_error
        expect(result.reason).to eq(:invalid)
        expect(result.message).to eq("trigger_type deployment_requested cannot be used by a namespace's policy")
      end
    end

    context 'with the tool call trigger' do
      let(:params) do
        super().merge(trigger_type: 'ai_agent.before_tool_call', actions: [{ 'type' => 'block' }], mode: 'enforce')
      end

      it 'creates the policy when ai_agent_tool_call_policies is enabled for the root group only' do
        stub_feature_flags(ai_agent_tool_call_policies: group)

        expect(service.execute).to be_success
      end

      context 'when ai_agent_tool_call_policies is disabled' do
        before do
          stub_feature_flags(ai_agent_tool_call_policies: false)
        end

        it 'refuses the policy', :aggregate_failures do
          result = nil

          expect { result = service.execute }
            .not_to change { Gitlab::PolicyStore.list(organization_id: organization.id).size }

          expect(result).to be_error
          expect(result.reason).to eq(:invalid)
          expect(result.message).to eq('AI agent tool call policies are not available')
        end
      end
    end
  end

  context 'with the tool call trigger on an organization container' do
    let(:params) do
      super().merge(trigger_type: 'ai_agent.before_tool_call', actions: [{ 'type' => 'block' }], mode: 'enforce')
    end

    it 'creates the policy when ai_agent_tool_call_policies is fully enabled' do
      expect(service.execute).to be_success
    end

    it 'refuses the policy when ai_agent_tool_call_policies is enabled for the organization only',
      :aggregate_failures do
      stub_feature_flags(ai_agent_tool_call_policies: organization)

      result = service.execute

      expect(result).to be_error
      expect(result.message).to eq('AI agent tool call policies are not available')
    end

    it 'refuses the policy when ai_agent_tool_call_policies is disabled', :aggregate_failures do
      stub_feature_flags(ai_agent_tool_call_policies: false)

      result = service.execute

      expect(result).to be_error
      expect(result.reason).to eq(:invalid)
    end
  end
end
