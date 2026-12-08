# frozen_string_literal: true

require 'spec_helper'

RSpec.describe API::Helpers::DuoWorkflowHelpers, feature_category: :duo_agent_platform do
  let(:helper) do
    Class.new do
      include API::Helpers::DuoWorkflowHelpers
      include Gitlab::Utils::StrongMemoize

      attr_accessor :params

      def current_user
        nil
      end

      def forbidden!(message)
        raise "403 Forbidden - #{message}"
      end
    end.new
  end

  let(:raising_helper) do
    Class.new do
      include API::Helpers::DuoWorkflowHelpers

      attr_accessor :current_user

      def forbidden!(message)
        raise message
      end
    end.new
  end

  describe '#workflow_context_generation_service' do
    let_it_be(:project) { create(:project) }
    let_it_be(:service_account) { create(:user, :ai_service_account) }

    before do
      helper.params = { environment: environment, workflow_definition: 'developer/v1' }
    end

    context 'with a local environment' do
      let(:environment) { 'ide' }

      it 'passes the surface the request environment resolves' do
        expect(::Ai::ToolRules::GovernanceSurface).to receive(:from_environment)
          .with('ide', container: project, workflow_definition: 'developer/v1').and_call_original
        expect(::Ai::DuoWorkflows::WorkflowContextGenerationService).to receive(:new)
          .with(hash_including(surface: :ide, container: project)).and_call_original

        helper.workflow_context_generation_service(container: project, service_account: service_account)
      end
    end

    context 'with an explicit workflow definition' do
      let(:environment) { 'web' }

      it 'resolves the surface against the explicit definition, not the request param' do
        expect(::Ai::DuoWorkflows::WorkflowContextGenerationService).to receive(:new)
          .with(hash_including(surface: :web, workflow_definition: 'security_review/v1')).and_call_original

        helper.workflow_context_generation_service(container: project, service_account: service_account,
          workflow_definition: 'security_review/v1')
      end
    end

    context 'without an environment' do
      let(:environment) { nil }

      it 'falls back to the web surface' do
        expect(::Ai::DuoWorkflows::WorkflowContextGenerationService).to receive(:new)
          .with(hash_including(surface: ::Ai::ToolRules::GovernanceSurface::WEB)).and_call_original

        helper.workflow_context_generation_service(container: project, service_account: service_account)
      end
    end
  end

  describe '#start_workflow_params' do
    let_it_be(:user) { create(:user) }
    let_it_be(:project) { create(:project) }
    let_it_be(:service_account) { create(:user, :ai_service_account) }

    let(:workflow) do
      build_stubbed(:duo_workflows_workflow, id: 1, project: project, execution_mode: :background,
        environment: :ide, workflow_definition: workflow_definition)
    end

    let(:workflow_context_service) do
      instance_double(
        ::Ai::DuoWorkflows::WorkflowContextGenerationService,
        generate_oauth_token_with_composite_identity_support: ServiceResponse.success(
          payload: { oauth_access_token: instance_double(Doorkeeper::AccessToken, plaintext_token: 'oauth-token') }
        ),
        duo_agent_platform_feature_setting: nil
      )
    end

    before do
      helper.params = { workflow_definition: workflow_definition }
      allow(helper).to receive_messages(
        current_user: user,
        workflow_context_generation_service: workflow_context_service,
        find_request_namespace: nil,
        find_project: project,
        headers: {}
      )
      allow(Gitlab::DuoWorkflow::Client).to receive(:metadata).and_return({})
    end

    context 'with a foundational flow' do
      let(:workflow_definition) { 'developer/v1' }
      let(:resolved_params) do
        { flow_config_id: 'developer', flow_config_schema_version: 'v1', flow_version: '^3.0.0' }
      end

      it 'uses the resolved flow ID, version, and schema version for both the token and start parameters' do
        expect(::Ai::DuoWorkflows::FoundationalFlowStartParamsResolver).to receive(:call)
          .with(workflow_definition, project, user: user)
          .once
          .and_return(resolved_params)
        expect(workflow_context_service).to receive(:generate_workflow_token)
          .with(flow_config_id: 'developer', flow_version: '^3.0.0', flow_config_schema_version: 'v1', workflow_id: 1)
          .and_return(ServiceResponse.success(payload: { token: 'workflow-token' }))

        expect(helper.start_workflow_params(workflow, container: project, service_account: service_account))
          .to include(resolved_params)
      end

      it 'binds the GitLab API token to the workflow' do
        allow(::Ai::DuoWorkflows::FoundationalFlowStartParamsResolver).to receive(:call).and_return(resolved_params)
        allow(workflow_context_service).to receive(:generate_workflow_token)
          .and_return(ServiceResponse.success(payload: { token: 'workflow-token' }))

        helper.start_workflow_params(workflow, container: project, service_account: service_account)

        expect(helper).to have_received(:workflow_context_generation_service).with(hash_including(workflow_id: 1))
      end

      it "resolves the surface from the workflow's classification, not the request environment" do
        helper.params = { workflow_definition: workflow_definition, environment: 'ide' }
        allow(workflow_context_service).to receive(:generate_workflow_token)
          .and_return(ServiceResponse.success(payload: { token: 'workflow-token' }))

        helper.start_workflow_params(workflow, container: project, service_account: service_account)

        expect(helper).to have_received(:workflow_context_generation_service)
          .with(hash_including(surface: ::Ai::ToolRules::GovernanceSurface::BACKGROUND))
      end

      it 'uses an explicitly authorized canonical definition instead of the request value' do
        helper.params = { workflow_definition: 'Developer' }

        expect(::Ai::DuoWorkflows::FoundationalFlowStartParamsResolver).to receive(:call)
          .with(workflow_definition, project, user: user)
          .once
          .and_return(resolved_params)
        expect(workflow_context_service).to receive(:generate_workflow_token)
          .with(flow_config_id: 'developer', flow_version: '^3.0.0', flow_config_schema_version: 'v1', workflow_id: 1)
          .and_return(ServiceResponse.success(payload: { token: 'workflow-token' }))

        expect(helper.start_workflow_params(workflow, container: project, service_account: service_account,
          workflow_definition: workflow_definition)).to include(resolved_params)
      end

      context 'when a token cannot be minted' do
        before do
          allow(::Ai::DuoWorkflows::FoundationalFlowStartParamsResolver).to receive(:call).and_return(resolved_params)
          allow(helper).to receive(:render_api_error!) { |message, status| raise "#{status} - #{message}" }
        end

        it 'renders the OAuth token error without minting a workflow token' do
          allow(workflow_context_service).to receive(:generate_oauth_token_with_composite_identity_support)
            .and_return(ServiceResponse.error(message: 'No OAuth token'))
          allow(workflow_context_service).to receive(:generate_workflow_token)

          expect { helper.start_workflow_params(workflow, container: project, service_account: service_account) }
            .to raise_error('forbidden - No OAuth token')
          expect(workflow_context_service).not_to have_received(:generate_workflow_token)
        end

        it 'renders the workflow token error' do
          allow(workflow_context_service).to receive(:generate_workflow_token)
            .and_return(ServiceResponse.error(message: 'No workflow token'))

          expect { helper.start_workflow_params(workflow, container: project, service_account: service_account) }
            .to raise_error('bad_request - No workflow token')
        end
      end
    end

    context 'with a foundational flow that resolves no flow_config_id' do
      let(:workflow_definition) { 'developer/v1' }

      before do
        allow(::Ai::DuoWorkflows::FoundationalFlowStartParamsResolver).to receive(:call).and_return({})
        allow(workflow_context_service).to receive(:generate_workflow_token)
          .and_return(ServiceResponse.success(payload: { token: 'workflow-token' }))
      end

      it 'is forbidden without minting a token', :aggregate_failures do
        expect { helper.start_workflow_params(workflow, container: project, service_account: service_account) }
          .to raise_error(/#{::Ai::DuoWorkflows::FoundationalFlowBinding::UNBOUND_ERROR}/o)
        expect(workflow_context_service).not_to have_received(:generate_workflow_token)
        expect(workflow_context_service).not_to have_received(:generate_oauth_token_with_composite_identity_support)
      end
    end

    describe '#workflow_credential_params when resuming a workflow' do
      let(:workflow_definition) { 'developer/v1' }
      let(:workflow) do
        build_stubbed(:duo_workflows_workflow, project: project, workflow_definition: workflow_definition)
      end

      subject(:credential_params) do
        helper.workflow_credential_params(
          container: project, service_account: service_account, workflow_definition: workflow_definition,
          workflow_id: workflow.id, workflow: workflow, surface: ::Ai::ToolRules::GovernanceSurface::WEB
        )
      end

      before do
        allow(::Ai::DuoWorkflows::FoundationalFlowStartParamsResolver).to receive(:call)
        allow(workflow).to receive(:foundational_flow_params).and_return(flow_params)
        allow(workflow_context_service).to receive(:generate_workflow_token)
          .and_return(ServiceResponse.success(payload: { token: 'workflow-token' }))
      end

      context 'when the session resolves its flow_config_id' do
        let(:flow_params) { { flow_config_id: 'developer', flow_config_schema_version: 'v1', flow_version: '^3.0.0' } }

        it 'mints the token with the session flow params', :aggregate_failures do
          expect(credential_params).to include(workflow_service_token: 'workflow-token')
          expect(workflow_context_service).to have_received(:generate_workflow_token).with(
            flow_config_id: 'developer', flow_version: '^3.0.0', flow_config_schema_version: 'v1',
            workflow_id: workflow.id
          )
          expect(::Ai::DuoWorkflows::FoundationalFlowStartParamsResolver).not_to have_received(:call)
        end
      end

      context 'when the session resolves no flow_config_id' do
        let(:flow_params) { {} }

        it 'is forbidden without minting a token', :aggregate_failures do
          expect { credential_params }.to raise_error(/#{::Ai::DuoWorkflows::FoundationalFlowBinding::UNBOUND_ERROR}/o)
          expect(workflow_context_service).not_to have_received(:generate_workflow_token)
          expect(workflow_context_service).not_to have_received(:generate_oauth_token_with_composite_identity_support)
        end
      end
    end

    describe 'source_branch' do
      let(:workflow_definition) { 'fix_pipeline/v1' }
      let(:definition) { ::Ai::Catalog::FoundationalFlow.fix_pipeline_v1 }

      subject(:source_branch) do
        helper.start_workflow_params(workflow, container: project, service_account: service_account)[:source_branch]
      end

      before do
        helper.params = { workflow_definition: workflow_definition, goal: '42' }
        allow(workflow_context_service).to receive(:generate_workflow_token)
          .and_return(ServiceResponse.success(payload: { token: 'workflow-token' }))
      end

      it 'falls back to the branch the flow resolves from the goal' do
        allow(definition).to receive(:resolve_source_branch_for)
          .with(project: project, goal: '42').and_return('resolved-branch')

        expect(source_branch).to eq('resolved-branch')
      end

      it 'uses the source branch the caller names' do
        helper.params[:source_branch] = 'explicit-branch'

        expect(definition).not_to receive(:resolve_source_branch_for)
        expect(source_branch).to eq('explicit-branch')
      end
    end

    context 'with a legacy flow' do
      let(:workflow_definition) { 'software_development' }

      it 'leaves the flow config unbound but still binds the token to the workflow' do
        expect(::Ai::DuoWorkflows::FoundationalFlowStartParamsResolver).to receive(:call)
          .with(workflow_definition, project, user: user)
          .once
          .and_return({})
        expect(workflow_context_service).to receive(:generate_workflow_token)
          .with(flow_config_id: nil, flow_version: nil, flow_config_schema_version: nil, workflow_id: 1)
          .and_return(ServiceResponse.success(payload: { token: 'workflow-token' }))

        expect(helper.start_workflow_params(workflow, container: project, service_account: service_account))
          .not_to have_key(:flow_config_id)
      end

      it 'does not declare report artifacts' do
        allow(::Ai::DuoWorkflows::FoundationalFlowStartParamsResolver).to receive(:call).and_return({})
        allow(workflow_context_service).to receive(:generate_workflow_token)
          .and_return(ServiceResponse.success(payload: { token: 'workflow-token' }))

        expect(helper.start_workflow_params(workflow, container: project, service_account: service_account))
          .not_to have_key(:report_artifacts)
      end
    end

    context 'with a foundational flow that declares report artifacts' do
      let(:workflow_definition) { 'bl_security/experimental' }
      let(:report_artifacts) { ::Ai::Catalog::FoundationalFlow.bl_security_experimental.report_artifacts }

      it 'forwards the report artifacts so the reports are collected' do
        allow(::Ai::DuoWorkflows::FoundationalFlowStartParamsResolver).to receive(:call)
          .and_return({ flow_config_id: 'bl_security', flow_config_schema_version: 'experimental' })
        allow(workflow_context_service).to receive(:generate_workflow_token)
          .and_return(ServiceResponse.success(payload: { token: 'workflow-token' }))

        expect(report_artifacts).to be_present
        expect(helper.start_workflow_params(workflow, container: project, service_account: service_account))
          .to include(report_artifacts: report_artifacts)
      end
    end
  end

  describe '#drop_created_workflow_on_error' do
    let_it_be(:user) { create(:user) }
    let_it_be(:project) { create(:project) }

    let(:helper) { raising_helper }

    before do
      helper.current_user = user
    end

    context 'when the workflow is in the created state' do
      let(:workflow) { create(:duo_workflows_workflow, user: user, project: project) }

      it 'drops the workflow, sets it to failed, and returns nil', :aggregate_failures do
        result = nil

        expect { result = helper.drop_created_workflow_on_error(workflow) }
          .to change { workflow.reload.status_name }.from(:created).to(:failed)
        expect(result).to be_nil
      end

      it 'sets the drop_reason to start_failed' do
        helper.drop_created_workflow_on_error(workflow)

        expect(workflow.reload.drop_reason).to eq('start_failed')
      end

      it 'audits the dropped workflow with DROP_AUDIT_EVENT_MESSAGE' do
        expect(::Gitlab::Audit::Auditor).to receive(:audit).with(
          hash_including(
            name: Ai::DuoWorkflows::Concerns::AuditedDrop::DROP_AUDIT_EVENT_NAME,
            author: user,
            message: Ai::DuoWorkflows::CreateAndStartWorkflowService::DROP_AUDIT_EVENT_MESSAGE
          )
        ).and_call_original

        helper.drop_created_workflow_on_error(workflow)
      end
    end

    context 'when the workflow is in a non-created state (already started)' do
      let(:workflow) { create(:duo_workflows_workflow, :running, user: user, project: project) }

      it 'does not drop the workflow and returns nil', :aggregate_failures do
        result = nil

        expect { result = helper.drop_created_workflow_on_error(workflow) }
          .not_to change { workflow.reload.status_name }
        expect(result).to be_nil
      end
    end

    context 'when workflow is nil' do
      it 'does nothing and returns nil' do
        expect(helper.drop_created_workflow_on_error(nil)).to be_nil
      end
    end
  end

  describe '#validate_flow_start_request!' do
    let_it_be(:user) { create(:user) }
    let_it_be(:project) { create(:project) }

    let(:goal_helper) do
      Class.new do
        include API::Helpers::DuoWorkflowHelpers

        attr_accessor :params, :current_user

        def bad_request!(message)
          raise ArgumentError, message
        end
      end.new
    end

    let(:container) { project }
    let(:definition) { ::Ai::Catalog::FoundationalFlow.code_review_v1 }
    let(:goal_result) { ServiceResponse.error(message: 'Merge request not found', reason: :invalid_goal) }
    let(:can_read_merge_request) { true }

    subject(:validate) { goal_helper.validate_flow_start_request!('code_review/v1', container, client_executed: true) }

    before do
      goal_helper.params = { goal: '42' }
      goal_helper.current_user = user
      allow(definition).to receive(:validate_start_request)
        .with(container: container, goal: '42', additional_context: nil, client_executed: true)
        .and_return(goal_result)
      allow(Ability).to receive(:allowed?).and_call_original
      allow(Ability).to receive(:allowed?).with(user, :read_merge_request, project)
        .and_return(can_read_merge_request)
    end

    context 'when the user can read merge requests' do
      it 'returns the validator message' do
        expect { validate }.to raise_error(ArgumentError, 'Merge request not found')
      end
    end

    context 'when the user cannot read merge requests' do
      let(:can_read_merge_request) { false }

      it 'returns a generic message' do
        expect { validate }.to raise_error(ArgumentError, 'Invalid goal')
      end
    end

    context 'when Standard reviews are unavailable' do
      let(:goal_result) do
        ServiceResponse.error(message: 'Standard reviews are turned off', reason: :standard_review_unavailable)
      end

      let(:can_use_agent_platform) { true }

      before do
        allow(Ability).to receive(:allowed?).with(user, :access_duo_agentic_chat, project)
          .and_return(can_use_agent_platform)
      end

      context 'when the user can use GitLab Duo Agent Platform but cannot read merge requests' do
        let(:can_read_merge_request) { false }

        it 'returns the validator message' do
          expect { validate }.to raise_error(ArgumentError, 'Standard reviews are turned off')
        end
      end

      context 'when the user can read merge requests but cannot use GitLab Duo Agent Platform' do
        let(:can_use_agent_platform) { false }

        it 'returns a generic message' do
          expect { validate }.to raise_error(ArgumentError, 'Invalid goal')
        end
      end
    end

    context 'when the container is not a project' do
      let_it_be(:group) { create(:group) }
      let(:container) { group }
      let(:goal_result) { ServiceResponse.error(message: 'Code reviews require a project context') }

      it 'returns the validator message' do
        expect { validate }.to raise_error(ArgumentError, 'Code reviews require a project context')
      end
    end

    context 'when the goal is valid' do
      let(:goal_result) { ServiceResponse.success(payload: { goal: '7' }) }

      it 'stores the normalized goal' do
        validate

        expect(goal_helper.params[:goal]).to eq('7')
      end
    end
  end

  describe '#verify_flow_composite_identity!' do
    let_it_be(:organization) { create(:organization) }
    let_it_be(:project) { create(:project, organization: organization) }
    let_it_be(:human) { create(:user) }
    let_it_be(:service_account) { create(:user, :service_account, organization: organization) }
    let_it_be(:other_service_account) { create(:user, :service_account, organization: organization) }

    let(:flow) { ::Ai::Catalog::FoundationalFlow.code_review_v1 }
    let(:composite_identity_actor) { service_account }
    let(:resolved) { ServiceResponse.success(payload: { service_account: service_account }) }

    let(:helper) { raising_helper }

    subject(:verify) { helper.verify_flow_composite_identity!(flow, project) }

    before do
      helper.current_user = human

      allow(::Gitlab::Auth::Identity)
        .to receive(:resolve_composite_identity_actor).with(human).and_return(composite_identity_actor)

      allow_next_instance_of(::Ai::Catalog::ItemConsumers::ResolveServiceAccountService) do |service|
        allow(service).to receive(:execute).and_return(resolved)
      end
    end

    it 'passes when the composite identity actor is the flow\'s resolved service account' do
      expect { verify }.not_to raise_error
    end

    shared_examples 'a forbidden request' do
      it 'is forbidden' do
        expect { verify }.to raise_error('This endpoint can only be accessed by Duo Workflow Service')
      end
    end

    context 'when the request carries no composite identity' do
      let(:composite_identity_actor) { nil }

      it_behaves_like 'a forbidden request'
    end

    context 'when the composite identity actor is not a service account' do
      let(:composite_identity_actor) { human }

      it_behaves_like 'a forbidden request'
    end

    context 'when the service account cannot be resolved for the container' do
      let(:resolved) { ServiceResponse.error(message: 'No service account') }

      it_behaves_like 'a forbidden request'
    end

    context 'when a different service account is resolved for the container' do
      let(:resolved) { ServiceResponse.success(payload: { service_account: other_service_account }) }

      it_behaves_like 'a forbidden request'
    end
  end

  describe '#validate_start_workflow_service_account!' do
    let(:composite_service_account) { build_stubbed(:user, :ai_service_account) }
    let(:plain_service_account) { build_stubbed(:user, :service_account) }
    let(:human) { build_stubbed(:user) }

    let(:helper) { raising_helper }

    subject(:validate) { helper.validate_start_workflow_service_account!(service_account) }

    context 'with a composite identity service account' do
      let(:service_account) { composite_service_account }

      it 'returns it, so the caller starts the workflow with it' do
        expect(validate).to eq(composite_service_account)
      end
    end

    shared_examples 'refuses to start the workflow' do
      it 'is forbidden, naming what is missing' do
        expect { validate }.to raise_error(described_class::COMPOSITE_IDENTITY_SERVICE_ACCOUNT_MESSAGE)
      end
    end

    context 'with a service account that does not enforce composite identity' do
      let(:service_account) { plain_service_account }

      it_behaves_like 'refuses to start the workflow'
    end

    context 'with a user who is not a service account' do
      let(:service_account) { human }

      it_behaves_like 'refuses to start the workflow'
    end

    context 'with no service account at all' do
      let(:service_account) { nil }

      it_behaves_like 'refuses to start the workflow'
    end
  end

  describe '#require_repository_for_flow!' do
    let_it_be(:project) { create(:project) }
    let_it_be(:group) { create(:group) }

    let(:container) { project }
    let(:start_workflow) { true }

    let(:helper) do
      Class.new do
        include API::Helpers::DuoWorkflowHelpers

        attr_accessor :params
        attr_reader :rendered_error

        def render_structured_api_error!(structured_message, status)
          @rendered_error = [structured_message, status]
        end
      end.new
    end

    before do
      helper.params = { start_workflow: start_workflow }
    end

    subject(:require_repository) { helper.require_repository_for_flow!(container) }

    context 'when start_workflow is present and the container is an empty-repo project' do
      it 'renders the structured 422 with reason repository_empty' do
        require_repository

        expect(helper.rendered_error).to eq(
          [
            {
              'message' => 'Repository is empty',
              'reason' => 'repository_empty'
            },
            :unprocessable_entity
          ]
        )
      end
    end

    context 'when start_workflow is not present' do
      let(:start_workflow) { nil }

      it 'does nothing' do
        require_repository

        expect(helper.rendered_error).to be_nil
      end
    end

    context 'when the container is a group' do
      let(:container) { group }

      it 'does nothing' do
        require_repository

        expect(helper.rendered_error).to be_nil
      end
    end

    context 'when the project has a repository' do
      let_it_be(:container) { create(:project, :repository) }

      it 'does nothing' do
        require_repository

        expect(helper.rendered_error).to be_nil
      end
    end
  end

  describe '#find_workflow_namespace!' do
    let_it_be(:user) { create(:user, :with_namespace) }
    let_it_be(:top_level_group) { create(:group, :private) }
    let_it_be(:subgroup) { create(:group, :private, parent: top_level_group) }
    let_it_be(:subgroup_project) { create(:project, group: subgroup, developers: user) }

    let(:helper) do
      Class.new do
        include ::API::Helpers
        include API::Helpers::DuoWorkflowHelpers

        attr_accessor :current_user

        def not_found!(resource)
          raise "#{resource} Not Found"
        end
      end.new
    end

    before do
      helper.current_user = user
      allow(helper).to receive(:check_organization_maintenance_mode_for!)
    end

    subject(:find_workflow_namespace) { helper.find_workflow_namespace!(id) }

    context 'when the user reaches the group only through a project' do
      let(:id) { top_level_group.id }

      it 'returns the group and checks maintenance mode' do
        expect(find_workflow_namespace).to eq(top_level_group)
        expect(helper).to have_received(:check_organization_maintenance_mode_for!).with(top_level_group)
      end
    end

    context 'when the id is a group path' do
      let(:id) { top_level_group.full_path }

      it 'returns the group' do
        expect(find_workflow_namespace).to eq(top_level_group)
      end
    end

    context 'when the id is the user namespace' do
      let(:id) { user.namespace.id }

      it 'returns the user namespace' do
        expect(find_workflow_namespace).to eq(user.namespace)
      end
    end

    context 'when the user has no access to the group' do
      let_it_be(:other_group) { create(:group, :private) }

      let(:id) { other_group.id }

      it 'raises not found' do
        expect { find_workflow_namespace }.to raise_error('Namespace Not Found')
      end
    end

    context 'when the namespace does not exist' do
      let(:id) { non_existing_record_id }

      it 'raises not found' do
        expect { find_workflow_namespace }.to raise_error('Namespace Not Found')
      end
    end
  end

  describe '#link_vulnerability_to_user_triggered_workflow' do
    let_it_be(:project) { create(:project) }
    let_it_be(:vulnerability) { create(:vulnerability, :with_finding, project: project) }
    let_it_be(:workflow) do
      create(:duo_workflows_workflow, project: project,
        workflow_definition: 'resolve_sast_vulnerability/v1')
    end

    before do
      helper.params = { goal: vulnerability.id.to_s, project_id: project.id }
      allow(helper).to receive(:find_project).with(project.id).and_return(project)
    end

    it 'creates a Vulnerabilities::TriggeredWorkflow row linking the vulnerability and workflow' do
      expect { helper.link_vulnerability_to_user_triggered_workflow(workflow) }
        .to change { ::Vulnerabilities::TriggeredWorkflow.count }.by(1)

      record = ::Vulnerabilities::TriggeredWorkflow.last
      expect(record.workflow_id).to eq(workflow.id)
      expect(record.vulnerability_occurrence_id).to eq(vulnerability.finding_id)
      expect(record.workflow_name).to eq('resolve_sast_vulnerability')
    end

    context 'when the workflow_definition is not one of the vulnerability definitions' do
      let(:other_workflow) { create(:duo_workflows_workflow, workflow_definition: 'software_developer') }

      it 'is a no-op' do
        expect { helper.link_vulnerability_to_user_triggered_workflow(other_workflow) }
          .not_to change { ::Vulnerabilities::TriggeredWorkflow.count }
      end
    end

    context 'when the workflow is nil' do
      it 'returns without creating a row' do
        expect { helper.link_vulnerability_to_user_triggered_workflow(nil) }
          .not_to change { ::Vulnerabilities::TriggeredWorkflow.count }
      end
    end

    context 'when the goal does not resolve to a vulnerability' do
      before do
        helper.params = { goal: '999999', project_id: project.id }
      end

      it 'is a no-op' do
        expect { helper.link_vulnerability_to_user_triggered_workflow(workflow) }
          .not_to change { ::Vulnerabilities::TriggeredWorkflow.count }
      end
    end

    context 'when the resulting row is invalid' do
      it 'rescues the error, tracks it, and returns nil' do
        invalid_workflow = create(:duo_workflows_workflow,
          workflow_definition: 'resolve_sast_vulnerability/v1',
          project: create(:project))

        expect(::Gitlab::ErrorTracking).to receive(:track_exception).with(
          an_instance_of(ActiveRecord::RecordInvalid),
          hash_including(workflow_id: invalid_workflow.id)
        )

        expect(helper.link_vulnerability_to_user_triggered_workflow(invalid_workflow)).to be_nil
      end
    end
  end

  describe '#vulnerability_from_goal' do
    let_it_be(:project) { create(:project) }
    let_it_be(:vulnerability) { create(:vulnerability, project: project) }
    let_it_be(:other_vulnerability) { create(:vulnerability) }

    before do
      allow(helper).to receive(:find_project).with(project.id).and_return(project)
      allow(helper).to receive(:find_project).with(nil).and_return(nil)
    end

    it 'returns the vulnerability when it belongs to the request project' do
      helper.params = { goal: vulnerability.id.to_s, project_id: project.id }

      expect(helper.vulnerability_from_goal).to eq(vulnerability)
    end

    it 'returns nil for a vulnerability in another project' do
      helper.params = { goal: other_vulnerability.id.to_s, project_id: project.id }

      expect(helper.vulnerability_from_goal).to be_nil
    end

    it 'returns nil without a project_id' do
      helper.params = { goal: vulnerability.id.to_s }

      expect(helper.vulnerability_from_goal).to be_nil
    end
  end

  describe '#push_ai_gateway_headers', :request_store, :saas_gitlab_com_subscriptions do
    let(:user) { build_stubbed(:user) }
    let(:group) { build_stubbed(:group) }
    let(:governing_namespace) { group }
    let(:written_headers) { {} }

    before do
      stub_feature_flags(internal_ai_usage: group)
      allow(helper).to receive(:current_user).and_return(user)
      allow(user).to receive_messages(allowed_to_use: nil)
      allow_next_instance_of(::Ai::UserAuthorizer) do |authorizer|
        allow(authorizer).to receive(:governing_namespace).and_return(governing_namespace)
      end
      allow(::CloudConnector).to receive(:ai_headers).and_return({})
      allow(helper).to receive(:header) { |name, value| written_headers[name] = value }
    end

    subject(:pushed_flags) do
      helper.push_ai_gateway_headers

      written_headers.fetch('x-gitlab-enabled-feature-flags').split(',')
    end

    it 'checks access against the governing namespace' do
      expect(user).to receive(:allowed_to_use)
        .with(:duo_workflow, unit_primitive_name: :duo_agent_platform, feature_setting: nil,
          root_namespace: governing_namespace)
        .and_return(nil)

      helper.push_ai_gateway_headers
    end

    it 'sends internal_ai_usage without building a Cloud Connector token' do
      expect(::CloudConnector::Tokens).not_to receive(:get)

      expect(pushed_flags).to include('internal_ai_usage')
    end

    context 'when the flag is disabled' do
      before do
        stub_feature_flags(internal_ai_usage: false)
      end

      it 'omits internal_ai_usage' do
        expect(pushed_flags).not_to include('internal_ai_usage')
      end
    end

    context 'when the governing namespace is outside the pilot' do
      let(:governing_namespace) { build_stubbed(:group) }

      it 'omits internal_ai_usage' do
        expect(pushed_flags).not_to include('internal_ai_usage')
      end
    end

    context 'when there is no governing namespace' do
      let(:governing_namespace) { nil }

      it 'omits internal_ai_usage' do
        expect(pushed_flags).not_to include('internal_ai_usage')
      end
    end
  end

  describe '#push_target_tool_governance_flag' do
    let_it_be(:group) { create(:group) }
    let_it_be(:project) { create(:project, group: create(:group, parent: group)) }

    before do
      allow(Gitlab::AiGateway).to receive(:push_feature_flag)
    end

    it "checks the flag on the session container's top-level group" do
      helper.push_target_tool_governance_flag(project)

      expect(Gitlab::AiGateway).to have_received(:push_feature_flag)
        .with(:duo_workflow_target_tool_governance, group)
    end

    it 'checks the flag without an actor when there is no container' do
      helper.push_target_tool_governance_flag(nil)

      expect(Gitlab::AiGateway).to have_received(:push_feature_flag)
        .with(:duo_workflow_target_tool_governance, nil)
    end
  end

  describe '#push_feature_flags' do
    let_it_be(:user) { create(:user) }

    before do
      allow(helper).to receive(:current_user).and_return(user)
      allow(Gitlab::AiGateway).to receive(:push_feature_flag)
    end

    it 'pushes duo_chat_clarification_question_tool feature flag' do
      helper.push_feature_flags

      expect(Gitlab::AiGateway).to have_received(:push_feature_flag)
        .with(:duo_chat_clarification_question_tool, user)
    end

    it 'pushes dap_parallel_subagents feature flag' do
      helper.push_feature_flags

      expect(Gitlab::AiGateway).to have_received(:push_feature_flag)
        .with(:dap_parallel_subagents, user)
    end

    it 'pushes dap_tool_image_input feature flag' do
      helper.push_feature_flags

      expect(Gitlab::AiGateway).to have_received(:push_feature_flag)
        .with(:dap_tool_image_input, user)
    end

    it 'pushes duo_chat_tool_call_limits feature flag' do
      helper.push_feature_flags

      expect(Gitlab::AiGateway).to have_received(:push_feature_flag)
        .with(:duo_chat_tool_call_limits, user)
    end

    it 'does not push ai_agent_tool_call_policies without a project' do
      helper.push_feature_flags(build_stubbed(:group))

      expect(Gitlab::AiGateway).not_to have_received(:push_feature_flag)
        .with(:ai_agent_tool_call_policies, anything)
    end

    context 'with a project', :request_store do
      let_it_be(:organization) { create(:organization) }
      let_it_be(:top_level_group) do
        create(:group, organization: organization).tap do |group|
          group.namespace_settings.update!(policy_store_experiment_enabled: true)
        end
      end

      let_it_be(:subgroup) { create(:group, parent: top_level_group, organization: organization) }
      let_it_be(:project) { create(:project, group: subgroup, organization: organization) }
      let_it_be(:root_namespace) { create(:group) }

      def create_tool_call_policy(*traits, **attributes)
        create(:govern_policy, *traits, organization: organization,
          trigger_type: ::Gitlab::PolicyStore::Triggers::AI_AGENT_TOOL_CALL_REQUESTED, **attributes)
      end

      def pushed_flag?
        helper.push_feature_flags(root_namespace, project: project)

        Gitlab::AiGateway.enabled_feature_flags.include?(:ai_agent_tool_call_policies)
      end

      before do
        allow(Gitlab::AiGateway).to receive(:push_feature_flag).and_call_original
        stub_application_setting(policy_store_experiment_enabled: true)
        stub_licensed_features(security_orchestration_policies: true)
        stub_feature_flags(security_policies_v2: true, ai_agent_tool_call_policies: top_level_group)
      end

      it 'pushes the flag for a policy on the top-level group' do
        create_tool_call_policy(namespace: top_level_group)

        expect(pushed_flag?).to be(true)
      end

      it 'pushes the flag for a policy on a subgroup in the project\'s chain' do
        create_tool_call_policy(namespace: subgroup)

        expect(pushed_flag?).to be(true)
      end

      it 'pushes the flag for a policy on the organization' do
        create_tool_call_policy(:without_namespace)

        expect(pushed_flag?).to be(true)
      end

      it 'does not push the flag without an applying policy' do
        create_tool_call_policy(namespace: create(:group, organization: organization))

        expect(pushed_flag?).to be(false)
      end

      it 'does not push the flag when the policy store experiment is inactive' do
        create_tool_call_policy(namespace: top_level_group)
        stub_application_setting(policy_store_experiment_enabled: false)

        expect(pushed_flag?).to be(false)
      end

      it 'does not push the flag when it is disabled for the project\'s top-level group' do
        create_tool_call_policy(namespace: top_level_group)
        stub_feature_flags(ai_agent_tool_call_policies: root_namespace)

        expect(::Govern::PolicyEngine::PolicySet).not_to receive(:any?)
        expect(pushed_flag?).to be(false)
      end

      it 'pushes the flag when the policy lookup fails' do
        allow(::Govern::PolicyEngine::PolicySet).to receive(:any?).and_raise(::Gitlab::PolicyStore::Error, 'down')
        allow(Gitlab::ErrorTracking).to receive(:track_exception)

        expect(pushed_flag?).to be(true)
        expect(Gitlab::ErrorTracking).to have_received(:track_exception)
          .with(an_instance_of(::Gitlab::PolicyStore::Error), project_id: project.id)
      end

      it 'pushes the flag when the policy lookup times out' do
        allow(::Govern::PolicyEngine::PolicySet).to receive(:any?).and_raise(ActiveRecord::QueryCanceled)
        allow(Gitlab::ErrorTracking).to receive(:track_exception)

        expect(pushed_flag?).to be(true)
        expect(Gitlab::ErrorTracking).to have_received(:track_exception)
          .with(an_instance_of(ActiveRecord::QueryCanceled), project_id: project.id)
      end
    end

    it 'pushes dap_workspace_agents feature flag' do
      helper.push_feature_flags

      expect(Gitlab::AiGateway).to have_received(:push_feature_flag)
        .with(:dap_workspace_agents, user)
    end

    it 'pushes ai_model_release feature flag' do
      helper.push_feature_flags

      expect(Gitlab::AiGateway).to have_received(:push_feature_flag)
        .with(:ai_model_release, user)
    end

    it 'pushes ai_model_catalog feature flag' do
      helper.push_feature_flags

      expect(Gitlab::AiGateway).to have_received(:push_feature_flag)
        .with(:ai_model_catalog, user)
    end

    it 'pushes dap_for_each feature flag' do
      helper.push_feature_flags

      expect(Gitlab::AiGateway).to have_received(:push_feature_flag)
        .with(:dap_for_each, user)
    end

    it 'pushes duo_auto_mode_classifier feature flag for the user, with or without tool governance' do
      stub_feature_flags(duo_workflow_local_tool_governance: false)

      helper.push_feature_flags

      expect(Gitlab::AiGateway).to have_received(:push_feature_flag)
        .with(:duo_auto_mode_classifier, user)
    end

    it 'pushes dap_discussion_lookup_early_stop feature flag' do
      helper.push_feature_flags

      expect(Gitlab::AiGateway).to have_received(:push_feature_flag)
        .with(:dap_discussion_lookup_early_stop, user)
    end

    context 'with the duo_developer_model_routing experiment' do
      let_it_be(:root_namespace) { create(:group) }

      let(:auto_routing_enabled) { true }

      before do
        allow(::Ai::ModelSelection::AutoRouting).to receive(:enabled?).and_return(false)
        allow(::Ai::ModelSelection::AutoRouting).to receive(:enabled?)
          .with(user, namespace: root_namespace).and_return(auto_routing_enabled)
      end

      it 'pushes the flag for the duo_developer flow' do
        helper.push_feature_flags(root_namespace, feature_setting_name: :duo_developer)

        expect(Gitlab::AiGateway).to have_received(:push_feature_flag)
          .with(:duo_developer_model_routing, user)
      end

      context 'when auto routing is not enabled for the namespace' do
        let(:auto_routing_enabled) { false }

        it 'does not push the flag' do
          helper.push_feature_flags(root_namespace, feature_setting_name: :duo_developer)

          expect(Gitlab::AiGateway).not_to have_received(:push_feature_flag)
            .with(:duo_developer_model_routing, user)
        end
      end

      it 'does not push the flag for another flow' do
        helper.push_feature_flags(root_namespace, feature_setting_name: :duo_agent_platform)

        expect(Gitlab::AiGateway).not_to have_received(:push_feature_flag)
          .with(:duo_developer_model_routing, user)
      end

      # Callers that push headers without resolving a feature setting name, such as
      # push_ai_gateway_headers, must not push the flag.
      it 'does not push the flag when no feature setting name is given' do
        helper.push_feature_flags(root_namespace)

        expect(Gitlab::AiGateway).not_to have_received(:push_feature_flag)
          .with(:duo_developer_model_routing, user)
      end
    end
  end
end
