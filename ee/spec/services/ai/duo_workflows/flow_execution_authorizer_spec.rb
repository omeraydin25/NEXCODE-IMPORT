# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::DuoWorkflows::FlowExecutionAuthorizer, feature_category: :duo_agent_platform do
  let_it_be_with_reload(:group) { create(:group) }
  let_it_be_with_reload(:project) { create(:project, group: group) }
  let_it_be(:user) { create(:user, developer_of: [group, project]) }

  let_it_be(:catalog_item) do
    create(:ai_catalog_item, :flow, :public, foundational_flow_reference: 'developer/v1')
  end

  let(:workflow_definition) { 'developer/v1' }
  let(:container) { group }
  let(:start_workflow) { false }
  let(:item_consumer_id) { nil }
  let(:caller_can_execute) { true }
  let(:resolve_service_account) { true }
  let(:on_workhorse) { false }

  subject(:result) do
    described_class.new(
      current_user: user,
      container: container,
      workflow_definition: workflow_definition,
      start_workflow: start_workflow,
      item_consumer_id: item_consumer_id,
      caller_can_execute: caller_can_execute,
      resolve_service_account: resolve_service_account,
      on_workhorse: on_workhorse
    ).execute
  end

  before do
    # The shared FoundationalFlow instance memoizes #catalog_item, which would leak
    # across spec files.
    allow(::Ai::Catalog::FoundationalFlow.developer_v1).to receive(:catalog_item)
      .and_return(catalog_item)

    stub_licensed_features(ai_features: true)
    project.project_setting.update!(duo_features_enabled: true)

    # Access, stubbed so these examples isolate the classification from chat policy.
    allow(Ability).to receive(:allowed?).and_call_original
    allow(Ability).to receive(:allowed?).with(user, :access_duo_agentic_chat, group).and_return(true)
    allow(Ability).to receive(:allowed?).with(user, :access_duo_agentic_chat, project).and_return(true)
  end

  shared_examples 'a background run' do
    it 'applies AI catalog governance' do
      expect(result).to be_error
      expect(result.reason).to eq(:forbidden)
    end

    it 'does not fall back to the client-executed checks' do
      expect(Ability).not_to receive(:allowed?).with(user, :access_duo_agentic_chat, anything)

      expect(result).to be_error
    end
  end

  shared_examples 'a client-executed run' do
    it 'does not apply AI catalog governance' do
      expect(Ability).not_to receive(:allowed?).with(user, :execute_ai_catalog_item, anything)

      expect(result).to be_success
    end

    it 'does not resolve a service account' do
      expect(::Ai::Catalog::ItemConsumers::ResolveServiceAccountService).not_to receive(:new)

      expect(result.payload[:service_account]).to be_nil
    end
  end

  describe '#execute' do
    context 'when the workflow definition is not a catalog flow and not chat' do
      where(:definition) { ['custom_flow', nil] }

      with_them do
        let(:workflow_definition) { definition }

        it 'is not governed here and leaves the checks to CreateWorkflowService' do
          expect(Ability).not_to receive(:allowed?).with(user, :execute_ai_catalog_item, anything)
          expect(Ability).not_to receive(:allowed?).with(user, :access_duo_agentic_chat, anything)

          expect(result).to be_success
          expect(result.payload[:execution]).to be_nil
          expect(result.payload[:workflow_definition]).to be_nil
        end
      end
    end

    context 'when the workflow definition is a chat-family flow' do
      where(:definition) { ['chat', 'agentic_chat/v1'] }

      with_them do
        let(:workflow_definition) { definition }

        context 'when the caller can execute the run itself' do
          it_behaves_like 'a client-executed run'

          it 'reports the classification without applying the chat access gates' do
            expect(Ability).not_to receive(:allowed?).with(user, :access_duo_agentic_chat, anything)

            expect(result.payload[:execution]).to be_client_executed
          end

          it 'returns the chat definition unchanged, as there is no catalog flow to canonicalize' do
            expect(result.payload[:workflow_definition]).to eq(definition)
          end
        end

        context 'when the caller cannot execute the run itself' do
          let(:caller_can_execute) { false }

          it 'is not governed here and leaves the chat-specific checks to CreateWorkflowService' do
            expect(Ability).not_to receive(:allowed?).with(user, :access_duo_agentic_chat, anything)

            expect(result).to be_success
            expect(result.payload[:execution]).to be_nil
          end
        end

        context 'when the caller asked GitLab to execute the run' do
          let(:start_workflow) { true }

          it 'rejects a CI start of GitLab Duo Chat', :aggregate_failures do
            expect(result).to be_error
            expect(result.reason).to eq(:forbidden)
            expect(result.message).to eq('GitLab Duo Chat sessions cannot be started as a CI workflow')
          end

          context 'when GitLab runs it on Workhorse' do
            let(:on_workhorse) { true }

            it 'classifies the run as background and leaves the chat gates to CreateWorkflowService',
              :aggregate_failures do
              expect(Ability).not_to receive(:allowed?).with(user, :access_duo_agentic_chat, anything)

              expect(result).to be_success
              expect(result.payload[:execution]).to be_background
              expect(result.payload[:service_account]).to be_nil
            end
          end
        end

        context 'when the caller named a catalog item consumer' do
          let(:item_consumer_id) { 1 }

          it 'is not governed here and leaves the chat-specific checks to CreateWorkflowService' do
            expect(result).to be_success
            expect(result.payload[:execution]).to be_nil
          end
        end
      end
    end

    context 'when the caller asks GitLab to start a flow it cannot bind the workflow token to #security' do
      let(:start_workflow) { true }

      where(:definition) do
        [
          'software_developer', 'secrets_fp_detection', 'software_development', 'ai_catalog_agent',
          'duo_planner/v1', nil
        ]
      end

      with_them do
        let(:workflow_definition) { definition }

        it 'refuses the run before any catalog or chat checks', :aggregate_failures do
          expect(Ability).not_to receive(:allowed?).with(user, :execute_ai_catalog_item, anything)
          expect(Ability).not_to receive(:allowed?).with(user, :access_duo_agentic_chat, anything)

          expect(result).to be_error
          expect(result.reason).to eq(:forbidden)
          expect(result.message).to eq('This flow is not available')
        end
      end

      context 'when the caller runs the flow itself' do
        let(:start_workflow) { false }
        let(:workflow_definition) { 'software_developer' }

        it 'leaves the run to CreateWorkflowService' do
          expect(result).to be_success
          expect(result.payload[:execution]).to be_nil
        end
      end

      # A Workhorse session runs with the user's own token, so there is no workflow token to bind.
      context 'when the agent starts as a session on Workhorse' do
        let(:workflow_definition) { 'duo_planner/v1' }
        let(:on_workhorse) { true }

        it 'allows it' do
          expect(result).to be_success
          expect(result.payload[:workflow_definition]).to eq('duo_planner/v1')
        end
      end
    end

    context 'when another foundational agent is started as a CI workflow' do
      let(:workflow_definition) { 'analytics_agent/v1' }
      let(:start_workflow) { true }
      let(:can_create_background_workflow) { true }

      before do
        allow(Ability).to receive(:allowed?).with(user, :create_duo_workflow_for_ci, container)
          .and_return(can_create_background_workflow)
      end

      it 'classifies the run as background and leaves the chat gates to CreateWorkflowService', :aggregate_failures do
        expect(Ability).not_to receive(:allowed?).with(user, :access_duo_agentic_chat, anything)

        expect(result).to be_success
        expect(result.payload[:execution]).to be_background
        expect(result.payload[:workflow_definition]).to eq('analytics_agent/v1')
      end

      context 'when the user cannot create a background workflow' do
        let(:can_create_background_workflow) { false }

        it 'is forbidden', :aggregate_failures do
          expect(result).to be_error
          expect(result.reason).to eq(:forbidden)
          expect(result.message).to eq('You do not have permission to start this agent as a CI workflow')
        end

        context 'when the agent is not started as a CI workflow' do
          let(:start_workflow) { false }

          it 'does not apply the background floor' do
            expect(Ability).not_to receive(:allowed?).with(user, :create_duo_workflow_for_ci, anything)

            expect(result).to be_success
          end
        end

        context 'when the session runs on Workhorse as the user' do
          let(:on_workhorse) { true }

          it 'does not apply the background floor', :aggregate_failures do
            expect(Ability).not_to receive(:allowed?).with(user, :create_duo_workflow_for_ci, anything)

            expect(result).to be_success
            expect(result.payload[:execution]).to be_background
          end
        end
      end
    end

    context 'when the flow has no catalog item yet' do
      before do
        allow(::Ai::Catalog::FoundationalFlow.developer_v1).to receive(:catalog_item)
          .and_return(nil)
      end

      it 'skips governance entirely and logs a warning' do
        expect(Ability).not_to receive(:allowed?).with(user, :execute_ai_catalog_item, anything)
        expect(Ability).not_to receive(:allowed?).with(user, :access_duo_agentic_chat, anything)

        expect(::Gitlab::AppLogger).to receive(:warn).with(
          hash_including(
            'class_name' => described_class.name,
            'duo_workflow_definition' => workflow_definition,
            'message' => 'Foundational flow has no catalog item, skipping flow execution authorization'
          )
        )

        expect(result).to be_success
        expect(result.payload[:execution]).to be_nil
        expect(result.payload[:service_account]).to be_nil
      end

      context 'when the flow is named by its display name' do
        let(:workflow_definition) { 'Developer' }

        it 'still returns the canonical workflow definition' do
          expect(result.payload[:workflow_definition]).to eq('developer/v1')
        end
      end
    end

    context 'with a run that the client executes' do
      where(:container_description) { %w[group project] }

      with_them do
        let(:container) { container_description == 'group' ? group : project }

        it_behaves_like 'a client-executed run'

        it 'reports the classification' do
          expect(result.payload[:execution]).to be_client_executed
        end

        it 'requires agentic chat access on the container' do
          allow(Ability).to receive(:allowed?)
            .with(user, :access_duo_agentic_chat, container).and_return(false)

          expect(result).to be_error
          expect(result.message).to eq('GitLab Duo Agent Platform is not available for this namespace')
        end
      end
    end

    context 'when the flow can only run on a GitLab-hosted runner' do
      let(:container) { project }

      before do
        stub_flow(gitlab_hosted_runner_only: true)
      end

      it 'is refused' do
        expect(result).to be_error
        expect(result.message).to eq('This flow can only be run in GitLab, not from an IDE or CLI session')
      end

      it 'gives the generic unavailable message when the flow is also unavailable for another reason' do
        stub_flow(available_for?: false)

        expect(result).to be_error
        expect(result.message).to eq('This flow is not available')
      end

      it 'is refused on a group container too' do
        allow(Ability).to receive(:allowed?).with(user, :access_duo_agentic_chat, group).and_return(true)

        result = described_class.new(
          current_user: user, container: group, workflow_definition: workflow_definition,
          start_workflow: start_workflow, item_consumer_id: item_consumer_id,
          caller_can_execute: caller_can_execute, resolve_service_account: resolve_service_account
        ).execute

        expect(result).to be_error
        expect(result.message).to eq('This flow can only be run in GitLab, not from an IDE or CLI session')
      end

      it 'is not refused on the background path' do
        create(:ai_catalog_item_consumer, item: catalog_item, project: project)
        allow(Ability).to receive(:allowed?).with(user, :execute_ai_catalog_item, anything).and_return(true)

        bg = described_class.for_background_caller(
          current_user: user, container: container, workflow_definition: workflow_definition,
          resolve_service_account: false
        ).execute

        expect(bg).to be_success
        expect(bg.payload[:execution]).to be_background
      end

      context 'when the refusal feature flag is disabled' do
        before do
          stub_feature_flags(duo_hosted_runner_only_refusal: false)
        end

        it 'is allowed as a client-executed run' do
          expect(result).to be_success
          expect(result.payload[:execution]).to be_client_executed
        end
      end
    end

    context 'when the flow has no gitlab_hosted_runner_only restriction' do
      let(:container) { project }

      it 'is allowed as a client-executed run' do
        expect(result).to be_success
        expect(result.payload[:execution]).to be_client_executed
      end
    end

    context 'when the workflow definition is a display name' do
      let(:workflow_definition) { 'Developer' }

      it 'returns the canonical workflow definition' do
        expect(result).to be_success
        expect(result.payload[:workflow_definition]).to eq('developer/v1')
      end
    end

    context 'with a group-scoped run that the client executes' do
      it 'is not subject to the owner foundational flows switch' do
        group.namespace_settings.update!(duo_foundational_flows_enabled: false)

        expect(result).to be_success
        expect(result.payload[:execution]).to be_client_executed
      end

      # Delegated to Ai::Catalog::FoundationalFlow#available_for?, so these assert the
      # delegation, not the rules. The generic message avoids disclosing flow maturity.
      it 'requires Ultimate for an Ultimate-only flow' do
        stub_flow(ultimate_only?: true)
        stub_licensed_features(ai_features: false)

        expect(result).to be_error
        expect(result.message).to eq('This flow is not available')
      end

      it 'requires beta consent for a beta flow' do
        stub_flow(beta?: true)
        stub_application_setting(instance_level_ai_beta_features_enabled: false)

        expect(result).to be_error
        expect(result.message).to eq('This flow is not available')
      end

      it 'honours the per-flow feature flag without naming it' do
        stub_flow(blocked_for?: true)

        expect(result).to be_error
        expect(result.message).to eq('This flow is not available')
      end

      it 'asks the flow whether the root ancestor is entitled to it' do
        stub_flow(available_for?: false)

        expect(::Ai::Catalog::FoundationalFlow.developer_v1).to receive(:available_for?).with(group)

        expect(result).to be_error
      end
    end

    context 'when the caller asked GitLab to execute the run' do
      let(:start_workflow) { true }

      it_behaves_like 'a background run'
    end

    context 'when the caller named a catalog item consumer' do
      let(:item_consumer_id) { 1 }

      it_behaves_like 'a background run'
    end

    context 'when the caller cannot perform the run itself' do
      let(:caller_can_execute) { false }

      it_behaves_like 'a background run'
    end

    context 'when the run is project-scoped' do
      let(:container) { project }

      it 'is client-executed, and the project flow allowlist does not apply' do
        expect(Ability).not_to receive(:allowed?).with(user, :execute_ai_catalog_item, anything)

        expect(result).to be_success
        expect(result.payload[:execution]).to be_client_executed
        expect(result.payload[:service_account]).to be_nil
      end

      it 'is not subject to the owner foundational flows switch on the project' do
        project.update!(duo_foundational_flows_enabled: false)

        expect(result).to be_success
        expect(result.payload[:execution]).to be_client_executed
      end
    end

    context 'when the container is a user namespace' do
      let(:container) { create(:namespace) }

      it 'is refused' do
        expect(result).to be_error
        expect(result.reason).to eq(:forbidden)
      end

      context 'when the caller asked GitLab to execute it' do
        let(:start_workflow) { true }

        it_behaves_like 'a background run'

        it 'says the flow needs a project or group' do
          expect(result.message).to eq('This flow can only run in the background in a project or group')
        end
      end
    end

    context 'with a background run in a project' do
      let(:start_workflow) { true }
      let(:container) { project }

      context 'when the flow is not enabled for the project' do
        before do
          allow(Ability).to receive(:allowed?)
            .with(user, :read_ai_catalog_item_consumer, project).and_return(can_read_item_consumers)
        end

        context 'when the user can see which flows are enabled' do
          let(:can_read_item_consumers) { true }

          it 'is refused with a message that says so' do
            expect(result).to be_error
            expect(result.reason).to eq(:forbidden)
            expect(result.message).to eq('This flow is not enabled for this project or group')
          end
        end

        context 'when the user cannot see which flows are enabled' do
          let(:can_read_item_consumers) { false }

          it 'is refused with a generic message' do
            expect(result).to be_error
            expect(result.reason).to eq(:forbidden)
            expect(result.message).to eq('This flow is not available, or you do not have permission to run it')
          end
        end
      end

      context 'when the flow is enabled but the user cannot execute it' do
        before do
          create(:ai_catalog_item_consumer, item: catalog_item, project: project)
          allow(Ability).to receive(:allowed?).with(user, :execute_ai_catalog_item, anything).and_return(false)
        end

        it 'is refused with a generic message' do
          expect(result).to be_error
          expect(result.reason).to eq(:forbidden)
          expect(result.message).to eq('This flow is not available, or you do not have permission to run it')
        end
      end
    end

    context 'with a background run that is allowed' do
      let(:start_workflow) { true }
      let(:container) { project }
      let(:service_account) { create(:user, :service_account) }

      before do
        create(:ai_catalog_item_consumer, item: catalog_item, project: project)
        allow(Ability).to receive(:allowed?).with(user, :execute_ai_catalog_item, anything).and_return(true)
        allow_next_instance_of(::Ai::Catalog::ItemConsumers::ResolveServiceAccountService) do |service|
          allow(service).to receive(:execute)
            .and_return(ServiceResponse.success(payload: { service_account: service_account }))
        end
      end

      it 'returns the service account the run executes as' do
        expect(result).to be_success
        expect(result.payload[:service_account]).to eq(service_account)
        expect(result.payload[:execution]).to be_background
      end

      context 'when the service account cannot be resolved' do
        before do
          allow_next_instance_of(::Ai::Catalog::ItemConsumers::ResolveServiceAccountService) do |service|
            allow(service).to receive(:execute).and_return(ServiceResponse.error(message: 'No item consumer found'))
          end
        end

        it 'is forbidden' do
          expect(result).to be_error
          expect(result.message).to eq('No item consumer found')
        end
      end

      context 'when the caller does not need a service account' do
        let(:resolve_service_account) { false }

        it 'does not resolve one' do
          expect(::Ai::Catalog::ItemConsumers::ResolveServiceAccountService).not_to receive(:new)

          expect(result).to be_success
        end
      end
    end
  end

  describe '.classify_interactive_run' do
    subject(:classification) { described_class.classify_interactive_run(workflow_definition: workflow_definition) }

    context 'when Workhorse can run the flow' do
      let(:workflow_definition) { 'slack_assistant/v1' }

      it { is_expected.to be_interactive }
    end

    context 'when the flow needs CI' do
      let(:workflow_definition) { 'developer/v1' }

      it { is_expected.to be_nil }
    end

    context 'when the definition is not a foundational flow' do
      let(:workflow_definition) { 'not_a_flow/v1' }

      it { is_expected.to be_nil }
    end
  end

  describe 'the sealed classification' do
    it 'cannot be constructed outside the authorizer' do
      expect { described_class::Classification.new(:client) }
        .to raise_error(NoMethodError, /private method/)
    end
  end

  describe 'entitlement conditions declared by Ai::Catalog::ItemConsumerPolicy' do
    # A client-executed run has no item consumer, so the policy cannot be evaluated and
    # the entitlement half is applied against the container instead. If the policy grows
    # a condition of its own, it must be accounted for in one of three ways, or this
    # fails.
    #
    # Scope: conditions the policy declares itself. Conditions it delegates to, such as
    # the AI catalog entitlement behind :execute_ai_catalog_item, are waived as a class
    # and are not enumerated here. See `waived` below.

    # Applied by the client-executed branch, through FoundationalFlow#available_for?.
    # blocked_by_settings folds the foundational-flow and ultimate-only checks the branch
    # applies together with custom-flow checks that are inert for a foundational flow.
    let(:applied) do
      %i[
        foundational_flow
        beta_foundational_flow
        beta_features_enabled
        blocked_by_settings
        foundational_flow_blocked
      ]
    end

    # Conditions a client-executed run is deliberately not subject to, with the reason.
    # The conditions the policy delegates to are waived as a class: a user may run any
    # flow definition locally, and one resembling a catalog item does not make the run a
    # use of the catalog.
    let(:waived) do
      {
        foundational_flow_in_allowlist: 'per-container flow enablement governs unattended execution only',
        flow_variables_available: 'gates reading consumer variables, which a client-executed run has none of',
        foundational_flows_available: 'the owner flows switch governs the unattended flows surface; ' \
          'a client-executed session answers to the Duo and CLI switches instead',
        pinned_version_available: 'version pinning describes what GitLab runs on the user behalf',
        pinned_version_draft: 'version pinning describes what GitLab runs on the user behalf'
      }
    end

    # Cannot apply to a foundational flow at all, so not a governance decision and not a
    # waiver.
    let(:not_applicable) do
      %i[
        third_party_flow_blocked
        software_factory
        ai_catalog_dap_factories_enabled
      ]
    end

    it 'accounts for every condition the policy declares itself' do
      accounted_for = applied + not_applicable + waived.keys
      unaccounted = ::Ai::Catalog::ItemConsumerPolicy.own_conditions.keys.map(&:to_sym) - accounted_for

      expect(unaccounted).to be_empty, <<~MESSAGE
        Ai::Catalog::ItemConsumerPolicy declares conditions that #{described_class} does
        not account for: #{unaccounted.join(', ')}.

        Apply the condition to the client-executed branch, or add it to
        `waived` above with the reason a client-executed run is deliberately not subject
        to it, or list it above as unable to apply to a foundational flow.
      MESSAGE
    end
  end

  def stub_flow(**stubs)
    flow = ::Ai::Catalog::FoundationalFlow.developer_v1
    stubs.each { |method, value| allow(flow).to receive(method).and_return(value) }
    allow(::Ai::Catalog::FoundationalFlow).to receive(:[]).and_call_original
    allow(::Ai::Catalog::FoundationalFlow).to receive(:[]).with('developer/v1').and_return(flow)
  end
end
