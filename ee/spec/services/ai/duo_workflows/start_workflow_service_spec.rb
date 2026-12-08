# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ::Ai::DuoWorkflows::StartWorkflowService, :request_store, feature_category: :duo_agent_platform do
  include FakeBlobHelpers

  let_it_be(:group) { create(:group) }
  let_it_be(:project) { create(:project, :repository, group: group) }
  let_it_be(:developer) { create(:user, developer_of: project) }
  let_it_be(:maintainer) { create(:user, maintainer_of: project) }
  let_it_be(:reporter) { create(:user, reporter_of: project) }
  let_it_be(:service_account) { create(:user, :service_account) }

  let(:image) { 'example.com/example-image:latest' }
  let(:duo_cli_version) { described_class::DUO_CLI_VERSION }
  let(:workflow) { create(:duo_workflows_workflow, user: maintainer, image: image, **container_params) }
  let(:container_params) { { project: project } }
  let(:duo_agent_platform_feature_setting) { nil }

  let(:params) do
    {
      goal: 'test-goal',
      workflow: workflow,
      workflow_oauth_token: 'test-oauth-token',
      workflow_service_token: 'test-service-token',
      workflow_metadata: { key: 'val' }.to_json,
      duo_agent_platform_feature_setting: duo_agent_platform_feature_setting,
      service_account: service_account
    }
  end

  before_all do
    project.add_member(service_account, Gitlab::Access::DEVELOPER)
  end

  shared_context 'with clean FoundationalFlow cache' do
    around do |example|
      ::Ai::Catalog::FoundationalFlow.instance_variable_set(:@storage, nil)
      ::Ai::Catalog::FoundationalFlow.instance_variable_set(:@raw_items, nil)
      example.run
    ensure
      ::Ai::Catalog::FoundationalFlow.instance_variable_set(:@storage, nil)
      ::Ai::Catalog::FoundationalFlow.instance_variable_set(:@raw_items, nil)
    end
  end

  shared_context 'with a foundational flow declaring coding_environment none' do
    include_context 'with clean FoundationalFlow cache'

    let(:workflow) do
      create(:duo_workflows_workflow, user: maintainer, image: image,
        workflow_definition: 'api_only_test/v1', **container_params)
    end

    before do
      allow(::Ai::Catalog::FoundationalFlow).to receive(:fixed_items).and_wrap_original do |original|
        original.call + [{
          foundational_flow_reference: 'api_only_test/v1',
          display_name: 'API Only Test',
          description: 'A test flow with no coding environment',
          feature_maturity: 'ga',
          ai_feature: 'duo_agent_platform',
          agent_privileges: [::Ai::DuoWorkflows::Workflow::AgentPrivileges::READ_WRITE_GITLAB],
          triggers: [],
          coding_environment: 'none'
        }]
      end
    end
  end

  shared_examples "success" do
    it 'creates a workload to execute workflow with the correct definition' do
      shadowed_project = project
      expect(Ci::Workloads::RunWorkloadService).to receive(:new).and_wrap_original do |method, **kwargs|
        project = kwargs[:project]
        workload_definition = kwargs[:workload_definition]
        expect(project).to eq(shadowed_project)
        expect(workload_definition.tags).to eq([::Ai::DuoWorkflows::Workflow.workload_tag_for(project)])
        expect(kwargs[:duo_workflow_definition]).to eq(workflow.workflow_definition)
        method.call(**kwargs)
      end

      expect(execute).to be_success

      workload_id = execute.payload[:workload_id]
      expect(workload_id).not_to be_nil
      expect(workflow.workflows_workloads.first).to have_attributes(project_id: project.id,
        workload_id: workload_id)

      workload = Ci::Workloads::Workload.find_by_id([workload_id])
      expect(workload.branch_name).to start_with('refs/workloads/')
    end
  end

  shared_examples 'forwards report_artifacts to workload definition' do
    context 'when params include report_artifacts' do
      let(:report_artifacts) { { 'sast' => ['gl-sast-report.json'] } }

      before do
        params[:report_artifacts] = report_artifacts
      end

      it 'sets artifacts_reports, restricted to developers, on the workload definition' do
        expect(Ci::Workloads::RunWorkloadService).to receive(:new).and_wrap_original do |method, **kwargs|
          expect(kwargs[:workload_definition].to_job_hash[:artifacts]).to eq(
            reports: { 'sast' => ['gl-sast-report.json'] },
            access: 'developer'
          )
          method.call(**kwargs)
        end

        expect(execute).to be_success
      end
    end

    context 'when params do not include report_artifacts' do
      it 'does not set artifacts_reports on the workload definition' do
        expect(Ci::Workloads::RunWorkloadService).to receive(:new).and_wrap_original do |method, **kwargs|
          expect(kwargs[:workload_definition].to_job_hash).not_to have_key(:artifacts)
          method.call(**kwargs)
        end

        expect(execute).to be_success
      end
    end

    context 'when report_artifacts is not a Hash' do
      before do
        params[:report_artifacts] = 'invalid'
        params[:flow_config_id] = 'test_flow'
      end

      it 'ignores the malformed value' do
        expect(Ci::Workloads::RunWorkloadService).to receive(:new).and_wrap_original do |method, **kwargs|
          expect(kwargs[:workload_definition].artifacts_reports).to be_nil
          method.call(**kwargs)
        end

        expect(execute).to be_success
      end

      it 'logs a warning with context' do
        expect(Gitlab::AppJsonLogger).to receive(:warn).with(hash_including(
          message: 'report_artifacts is not a Hash, ignoring',
          report_artifacts_class: 'String',
          foundational_flow_reference: 'test_flow',
          workflow_id: workflow.id,
          project_id: workflow.project_id
        ))

        execute
      end
    end
  end

  shared_examples 'failure' do
    it 'does not create a workload to execute workflow' do
      expect(execute).to be_error
      expect(execute.reason).to eq(:feature_unavailable)
      expect(execute.message).to eq('Can not execute workflow in CI')
    end
  end

  shared_examples 'successful flow config' do
    let(:flow_config) do
      { 'version' => 'experimental', 'environment' => 'remote' }
    end

    let(:schema_version) { 'experimental' }

    context 'when flow_config is provided' do
      let(:params) do
        super().merge(
          flow_config: flow_config,
          flow_config_schema_version: schema_version
        )
      end

      it 'sets DUO_WORKFLOW_FLOW_CONFIG as JSON string and DUO_WORKFLOW_FLOW_CONFIG_SCHEMA_VERSION' do
        expect(Ci::Workloads::RunWorkloadService)
          .to receive(:new).and_wrap_original do |method, **kwargs|
          workload_definition = kwargs[:workload_definition]
          variables = workload_definition.variables

          expect(variables[:DUO_WORKFLOW_FLOW_CONFIG]).to eq(::Gitlab::Json.dump(flow_config))
          expect(variables[:DUO_WORKFLOW_FLOW_CONFIG_SCHEMA_VERSION]).to eq(schema_version)
          method.call(**kwargs)
        end

        expect(execute).to be_success
      end

      it 'does not set DUO_WORKFLOW_FETCH_FLOW_CONFIG' do
        expect(Ci::Workloads::RunWorkloadService)
          .to receive(:new).and_wrap_original do |method, **kwargs|
          workload_definition = kwargs[:workload_definition]

          expect(workload_definition.variables).not_to have_key(:DUO_WORKFLOW_FETCH_FLOW_CONFIG)
          expect(workload_definition.commands).to include(%(echo $DUO_WORKFLOW_FLOW_CONFIG))
          expect(workload_definition.commands).not_to include(%(echo $DUO_WORKFLOW_FETCH_FLOW_CONFIG))
          expect(workload_definition.commands.join).not_to include('--fetch-flow-config')
          method.call(**kwargs)
        end

        expect(execute).to be_success
      end

      context 'when DWS fetches the flow config' do
        let(:params) { super().merge(fetch_flow_config: true) }

        it 'sets DUO_WORKFLOW_FETCH_FLOW_CONFIG and keeps DUO_WORKFLOW_FLOW_CONFIG as a fallback' do
          expect(Ci::Workloads::RunWorkloadService)
            .to receive(:new).and_wrap_original do |method, **kwargs|
            workload_definition = kwargs[:workload_definition]
            variables = workload_definition.variables

            expect(variables[:DUO_WORKFLOW_FLOW_CONFIG]).to eq(::Gitlab::Json.dump(flow_config))
            expect(variables[:DUO_WORKFLOW_FETCH_FLOW_CONFIG]).to eq('true')
            expect(workload_definition.commands).to include(%(echo $DUO_WORKFLOW_FETCH_FLOW_CONFIG))
            expect(workload_definition.commands).not_to include(%(echo $DUO_WORKFLOW_FLOW_CONFIG))
            method.call(**kwargs)
          end

          expect(execute).to be_success
        end

        it 'clears the flow config the installed duo-cli does not use, after the install' do
          expect(Ci::Workloads::RunWorkloadService)
            .to receive(:new).and_wrap_original do |method, **kwargs|
            commands = kwargs[:workload_definition].commands
            fallback_index = commands.index { |command| command.include?('--fetch-flow-config') }

            expect(fallback_index).to be > commands.index(%(duo --version || echo "duo version check failed"))
            expect(fallback_index).to be < commands.index { |command| command.include?('duo run --existing') }
            expect(commands[fallback_index]).to include(
              %(if duo run --help 2>&1 | grep -q -- '--fetch-flow-config'; then export DUO_WORKFLOW_FLOW_CONFIG=""),
              'export DUO_WORKFLOW_FETCH_FLOW_CONFIG=""; fi'
            )
            method.call(**kwargs)
          end

          expect(execute).to be_success
        end
      end
    end

    context 'when flow_config is not provided' do
      it 'sets DUO_WORKFLOW_FLOW_CONFIG as empty string and DUO_WORKFLOW_FLOW_CONFIG_SCHEMA_VERSION as nil' do
        expect(Ci::Workloads::RunWorkloadService)
          .to receive(:new).and_wrap_original do |method, **kwargs|
          workload_definition = kwargs[:workload_definition]
          variables = workload_definition.variables

          expect(variables[:DUO_WORKFLOW_FLOW_CONFIG]).to be_nil
          expect(variables[:DUO_WORKFLOW_FLOW_CONFIG_SCHEMA_VERSION]).to be_nil
          method.call(**kwargs)
        end

        expect(execute).to be_success
      end
    end

    context 'when flow_config is not in Hash format' do
      let(:params) do
        super().merge(
          flow_config: "flow_config",
          flow_config_schema_version: schema_version
        )
      end

      it 'sets DUO_WORKFLOW_FLOW_CONFIG as nil' do
        expect(Ci::Workloads::RunWorkloadService)
          .to receive(:new).and_wrap_original do |method, **kwargs|
          workload_definition = kwargs[:workload_definition]
          variables = workload_definition.variables

          expect(variables[:DUO_WORKFLOW_FLOW_CONFIG]).to be_nil

          method.call(**kwargs)
        end

        expect(execute).to be_success
      end
    end
  end

  shared_examples 'additional context' do
    let(:additional_context) do
      [
        {
          Category: "agent_user_environment",
          Content: "some content",
          Metadata: "{}"
        }
      ]
    end

    let(:params) do
      super().merge(
        additional_context: additional_context,
        source_branch: 'feature-branch',
        event_type: 'mention',
        triggering_conversation: 'explain this finding',
        client_context: 'Slack context'
      )
    end

    before do
      project.repository.create_branch('feature-branch', project.default_branch)
    end

    it 'forwards the flow params to BuildAdditionalContextService' do
      expect(::Ai::DuoWorkflows::BuildAdditionalContextService).to receive(:new).with(
        standard_context_params: {
          project: project,
          current_user: workflow.user,
          service_account: service_account,
          source_branch: 'feature-branch',
          session_url: workflow.web_url,
          ref: an_instance_of(String)
        },
        trigger_params: {
          event_type: 'mention',
          triggering_conversation: 'explain this finding'
        },
        additional_context: additional_context,
        client_context: 'Slack context',
        resource: nil,
        foundational_flow: workflow.foundational_flow,
        goal: 'test-goal'
      ).at_least(:once).and_call_original

      expect(execute).to be_success
    end

    it 'serializes the built context into DUO_WORKFLOW_ADDITIONAL_CONTEXT_CONTENT' do
      expect(Ci::Workloads::RunWorkloadService)
        .to receive(:new).and_wrap_original do |method, **kwargs|
        variables = kwargs[:workload_definition].variables
        parsed_context = ::Gitlab::Json::SafeParser.parse(variables[:DUO_WORKFLOW_ADDITIONAL_CONTEXT_CONTENT])

        expect(parsed_context.map { |ctx| ctx["Category"] }).to eq(
          %w[
            agent_user_environment agent_platform_standard_context agent_platform_trigger_context
            agent_platform_client_context
          ]
        )
        method.call(**kwargs)
      end

      expect(execute).to be_success
    end

    context 'when the workflow definition owns an additional_context_resolver' do
      let(:merge_request) { create(:merge_request, source_project: project) }
      let(:reviewer_data) { { "reviewers" => ["alice"] } }
      let(:workflow) do
        create(:duo_workflows_workflow, user: maintainer, image: image, workflow_definition: 'recommend_reviewers/v1',
          merge_request: merge_request, **container_params)
      end

      before do
        allow_next_instance_of(::Ai::Catalog::FoundationalFlow::RecommendReviewers::Context, merge_request) do |context|
          allow(context).to receive(:build).and_return(reviewer_data)
        end
      end

      it 'includes the flow envelope categories in DUO_WORKFLOW_ADDITIONAL_CONTEXT_CONTENT' do
        expect(Ci::Workloads::RunWorkloadService)
          .to receive(:new).and_wrap_original do |method, **kwargs|
          variables = kwargs[:workload_definition].variables
          parsed_context = ::Gitlab::Json::SafeParser.parse(variables[:DUO_WORKFLOW_ADDITIONAL_CONTEXT_CONTENT])

          categories = parsed_context.map { |ctx| ctx["Category"] }

          expect(categories).to include("agent_platform_recommend_reviewers_context")
          expect(categories).not_to include("reviewer_data")
          method.call(**kwargs)
        end

        expect(execute).to be_success
      end
    end

    context 'when workflow has a linked merge request (e.g. code_review)' do
      let(:merge_request) { create(:merge_request, source_project: project) }

      before do
        workflow.update!(merge_request: merge_request)
      end

      it 'passes the merge request as resource to BuildAdditionalContextService' do
        expect(::Ai::DuoWorkflows::BuildAdditionalContextService).to receive(:new)
          .with(hash_including(resource: merge_request))
          .at_least(:once).and_call_original

        expect(execute).to be_success
      end
    end

    context 'when workflow has a linked pipeline (e.g. fix_pipeline)' do
      let(:pipeline) { create(:ci_pipeline, project: project) }

      before do
        create(:duo_workflows_workflow_pipeline, workflow: workflow, pipeline: pipeline)
      end

      it 'passes the pipeline as resource to BuildAdditionalContextService' do
        expect(::Ai::DuoWorkflows::BuildAdditionalContextService).to receive(:new)
          .with(hash_including(resource: pipeline))
          .at_least(:once).and_call_original

        expect(execute).to be_success
      end
    end

    context 'when workflow definition is a vulnerability flow and goal is a vulnerability id' do
      let(:vulnerability) { create(:vulnerability, project: project) }
      let(:workflow) do
        create(:duo_workflows_workflow, user: maintainer, image: image, workflow_definition: 'secrets_fp_detection/v1',
          **container_params)
      end

      before do
        stub_licensed_features(security_dashboard: true)
        params.merge!(goal: vulnerability.id.to_s)
      end

      it 'passes the vulnerability as resource to BuildAdditionalContextService' do
        expect(::Ai::DuoWorkflows::BuildAdditionalContextService).to receive(:new)
          .with(hash_including(resource: vulnerability))
          .at_least(:once).and_call_original

        expect(execute).to be_success
      end

      context 'when the finding has a secret value' do
        let(:vulnerability) do
          create(:vulnerability, report_type: :secret_detection, project: project).tap do |v|
            create(:vulnerabilities_finding, :identifier, vulnerability: v, report_type: :secret_detection,
              project: project, raw_metadata: { 'raw_source_code_extract' => 'fake-secret' }.to_json)
          end
        end

        it 'sends the secret in the flow context categories' do
          secret_categories = %w[agent_platform_secrets_fp_detection_context secret_detection_context]

          expect(Ci::Workloads::RunWorkloadService)
            .to receive(:new).and_wrap_original do |method, **kwargs|
            variables = kwargs[:workload_definition].variables
            parsed_context = ::Gitlab::Json::SafeParser.parse(variables[:DUO_WORKFLOW_ADDITIONAL_CONTEXT_CONTENT])
            secret_envelopes = parsed_context.select { |ctx| secret_categories.include?(ctx["Category"]) }

            expect(secret_envelopes.pluck("Category")).to match_array(secret_categories)
            expect(secret_envelopes.pluck("Content").map { |c| ::Gitlab::Json::SafeParser.parse(c) })
              .to all(eq("secret_value" => "fake-secret"))
            method.call(**kwargs)
          end

          expect(execute).to be_success
        end
      end

      context 'when the user cannot read the vulnerability' do
        before do
          stub_licensed_features(security_dashboard: false)
        end

        it 'passes no resource to BuildAdditionalContextService' do
          expect(::Ai::DuoWorkflows::BuildAdditionalContextService).to receive(:new)
            .with(hash_including(resource: nil))
            .at_least(:once).and_call_original

          expect(execute).to be_success
        end
      end
    end
  end

  shared_context 'with Duo enabled' do
    before do
      allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(true)
      allow(maintainer).to receive(:allowed_to_use?).and_return(true)
    end
  end

  subject(:execute) { described_class.new(workflow: workflow, params: params).execute }

  context 'with workflow enablement checks' do
    using RSpec::Parameterized::TableSyntax
    where(:duo_features_enabled, :duo_remote_flows_enabled, :current_user,
      :shared_examples) do
      true  | false | ref(:maintainer) | 'failure'
      true  | true  | ref(:maintainer) | 'success'
      true  | true  | ref(:reporter)   | 'failure'
      false | true  | ref(:developer)  | 'failure'
      false | false | ref(:developer)  | 'failure'
      true  | true  | ref(:maintainer) | 'successful flow config'
      true  | true  | ref(:developer) | 'additional context'
    end

    with_them do
      before do
        allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(true)
        allow(current_user).to receive(:allowed_to_use?).and_return(true)
        project.project_setting.update!(duo_features_enabled: duo_features_enabled,
          duo_remote_flows_enabled: duo_remote_flows_enabled)
        workflow.update!(user: current_user)
      end

      include_examples params[:shared_examples]
    end
  end

  context 'when workflow is not project-level' do
    let(:container_params) { { namespace: group } }

    it 'returns an error' do
      expect(execute).to be_error
      expect(execute.reason).to eq(:unprocessable_entity)
      expect(execute.message).to eq('Only project-level workflow is supported')
    end
  end

  context 'with report_artifacts in params' do
    include_context 'with Duo enabled'

    before do
      project.project_setting.update!(duo_features_enabled: true, duo_remote_flows_enabled: true)
      workflow.update!(user: maintainer)
    end

    it_behaves_like 'forwards report_artifacts to workload definition'
  end

  context 'with source-stage retries', :aggregate_failures do
    include_context 'with Duo enabled'

    let(:workload) { Ci::Workloads::Workload.find(execute.payload.fetch(:workload_id)) }
    let(:build) { workload.pipeline.builds.sole }

    it 'passes a bounded source retry budget to the runner' do
      expect(execute).to be_success

      expect(build.variables.to_hash).to include('GET_SOURCES_ATTEMPTS' => '6')
    end

    it 'does not enable job-level retries that could replay agent side effects' do
      expect(execute).to be_success

      expect(build.options).not_to have_key(:retry)
    end
  end

  context 'when ci pipeline could not be created' do
    let(:pipeline) do
      instance_double(Ci::Pipeline, created_successfully?: false, full_error_messages: 'full error messages')
    end

    let(:service_response) { ServiceResponse.error(message: 'Error in creating pipeline', payload: pipeline) }

    before do
      allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(true)
      # rubocop:disable RSpec/AnyInstanceOf -- not the next instance
      allow_any_instance_of(User).to receive_messages(allowed_to_use?: true)
      allow_next_instance_of(::Ai::UserAuthorizer) do |authorizer|
        allow(authorizer).to receive(:allowed_to_use_for_resource?).and_return(true)
      end
      # rubocop:enable RSpec/AnyInstanceOf
      allow_next_instance_of(Ci::CreatePipelineService) do |instance|
        allow(instance).to receive(:execute).and_return(service_response)
      end
      project.project_setting.update!(duo_features_enabled: true, duo_remote_flows_enabled: true)
    end

    it 'does not start a pipeline to execute workflow' do
      expect(execute).to be_error
      expect(execute.reason).to eq(:workload_failure)
      expect(execute.message).to eq('Error in creating workload: full error messages')
    end
  end

  context 'when service_account is not provided' do
    include_context 'with Duo enabled'

    before do
      params.delete(:service_account)
    end

    it 'returns an error' do
      expect(execute).to be_error
      expect(execute.reason).to eq(:invalid_service_account)
      expect(execute.message).to include('Service account is required')
    end
  end

  context 'when service_account is set' do
    include_context 'with Duo enabled'

    it 'creates the workload as the service account' do
      expect(Ci::Workloads::RunWorkloadService)
        .to receive(:new).and_wrap_original do |method, **kwargs|
        expect(kwargs[:current_user]).to eq(service_account)
        method.call(**kwargs)
      end

      expect(execute).to be_success
    end

    it 'tags logs written while creating the workload with the session ID' do
      expect(Ci::Workloads::RunWorkloadService)
        .to receive(:new).and_wrap_original do |method, **kwargs|
        method.call(**kwargs).tap do |service|
          allow(service).to receive(:execute).and_wrap_original do |execute_method|
            expect(Gitlab::ApplicationContext.current_context_attribute(:duo_workflow_id)).to eq(workflow.id.to_s)
            execute_method.call
          end
        end
      end

      expect(execute).to be_success
    end
  end

  context 'with source_branch parameter' do
    before do
      allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(true)
      # rubocop:disable RSpec/AnyInstanceOf -- not the next instance
      allow_any_instance_of(User).to receive_messages(allowed_to_use?: true)
      allow_next_instance_of(::Ai::UserAuthorizer) do |authorizer|
        allow(authorizer).to receive(:allowed_to_use_for_resource?).and_return(true)
      end
      # rubocop:enable RSpec/AnyInstanceOf
      project.project_setting.update!(duo_features_enabled: true, duo_remote_flows_enabled: true)
    end

    it 'creates workload branch from source_branch and passes ref to RunWorkloadService when provided' do
      local_params = params.merge(source_branch: 'feature-branch')
      service = described_class.new(workflow: workflow, params: local_params)

      expect(::Ci::Workloads::WorkloadBranchService).to receive(:new).with(
        hash_including(source_branch: 'feature-branch')
      ).and_call_original

      expect(service.execute).to be_success
    end

    it 'passes nil when source_branch not provided' do
      expect(::Ci::Workloads::WorkloadBranchService).to receive(:new).with(
        hash_including(source_branch: nil)
      ).and_call_original

      expect(execute).to be_success
    end

    it 'returns error with reason when workload branch creation fails' do
      branch_error = ServiceResponse.error(message: 'Source ref not found', reason: :source_ref_not_found)
      allow_next_instance_of(::Ci::Workloads::WorkloadBranchService) do |service|
        allow(service).to receive(:execute).and_return(branch_error)
      end

      result = execute

      expect(result).to be_error
      expect(result.message).to eq('Source ref not found')
      expect(result.reason).to eq(:source_ref_not_found)
    end

    context 'when source_branch exists in the repository' do
      before do
        project.repository.create_branch('existing-feature-branch', project.default_branch)
      end

      it 'sets DUO_WORKFLOW_SOURCE_BRANCH to the source_branch' do
        local_params = params.merge(source_branch: 'existing-feature-branch')

        expect(Ci::Workloads::RunWorkloadService).to receive(:new).and_wrap_original do |method, **kwargs|
          variables = kwargs[:workload_definition].variables
          expect(variables[:DUO_WORKFLOW_SOURCE_BRANCH]).to eq('existing-feature-branch')
          method.call(**kwargs)
        end

        expect(described_class.new(workflow: workflow, params: local_params).execute).to be_success
      end
    end

    context 'when source_branch does not exist in the repository (e.g. deleted after MR merge)' do
      it 'falls back to the default branch for DUO_WORKFLOW_SOURCE_BRANCH' do
        local_params = params.merge(source_branch: 'deleted-source-branch')

        expect(Ci::Workloads::RunWorkloadService).to receive(:new).and_wrap_original do |method, **kwargs|
          variables = kwargs[:workload_definition].variables
          expect(variables[:DUO_WORKFLOW_SOURCE_BRANCH]).to eq(project.default_branch_or_main)
          method.call(**kwargs)
        end

        expect(described_class.new(workflow: workflow, params: local_params).execute).to be_success
      end
    end

    context 'when source_branch is nil' do
      it 'falls back to the default branch for DUO_WORKFLOW_SOURCE_BRANCH' do
        expect(Ci::Workloads::RunWorkloadService).to receive(:new).and_wrap_original do |method, **kwargs|
          variables = kwargs[:workload_definition].variables
          expect(variables[:DUO_WORKFLOW_SOURCE_BRANCH]).to eq(project.default_branch_or_main)
          method.call(**kwargs)
        end

        expect(execute).to be_success
      end
    end
  end

  context 'with workspace agents' do
    include_context 'with Duo enabled'

    let(:agents) do
      [{ 'name' => 'reviewer', 'description' => 'Reviews diffs.', 'toolset' => %w[read_file], 'prompt' => 'Be picky.' }]
    end

    before do
      allow_next_instance_of(::Gitlab::DuoWorkflow::WorkspaceAgentsReader) do |reader|
        allow(reader).to receive(:agents).and_return(agents)
      end
    end

    def workload_variables
      variables = nil
      expect(Ci::Workloads::RunWorkloadService).to receive(:new).and_wrap_original do |method, **kwargs|
        variables = kwargs[:workload_definition].variables
        method.call(**kwargs)
      end

      expect(execute).to be_success
      variables
    end

    it 'passes the agents to the CLI as JSON' do
      expect(workload_variables[:DUO_WORKFLOW_AGENTS]).to eq(::Gitlab::Json.dump(agents))
    end

    context 'when the repository declares no agents' do
      let(:agents) { [] }

      it 'passes an empty list' do
        expect(workload_variables[:DUO_WORKFLOW_AGENTS]).to eq('[]')
      end
    end

    context 'when the dap_workspace_agents feature flag is disabled' do
      before do
        stub_feature_flags(dap_workspace_agents: false)
      end

      it 'passes an empty list without reading the repository' do
        expect(::Gitlab::DuoWorkflow::WorkspaceAgentsReader).not_to receive(:new)

        expect(workload_variables[:DUO_WORKFLOW_AGENTS]).to eq('[]')
      end
    end
  end

  context 'with custom image configuration' do
    let(:custom_image) { 'registry.gitlab.com/custom/image:v1.0' }
    let(:duo_config) { instance_double(::Gitlab::DuoAgentPlatform::Config) }

    before do
      allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(true)
      allow(maintainer).to receive(:allowed_to_use?).and_return(true)
      project.project_setting.update!(duo_features_enabled: true, duo_remote_flows_enabled: true)
      allow(::Gitlab::DuoAgentPlatform::Config).to receive(:new).with(project).and_return(duo_config)
    end

    context 'when .gitlab/duo/agent-config.yml exists with valid configuration' do
      before do
        allow(duo_config).to receive_messages(
          config_present?: true,
          reference_repository_path: nil,
          default_image: custom_image,
          id_tokens: nil,
          setup_script: nil,
          cache_config: nil,
          network_policy: nil,
          valid_format?: true
        )
      end

      context 'when workflow has no image specified' do
        let(:image) { nil }

        it 'uses the configured image from .gitlab/duo/agent-config.yml' do
          expect(Ci::Workloads::RunWorkloadService)
            .to receive(:new).and_wrap_original do |method, **kwargs|
            workload_definition = kwargs[:workload_definition]
            expect(workload_definition.image).to eq(custom_image)
            method.call(**kwargs)
          end

          expect(execute).to be_success
        end

        context 'when the flow declares coding_environment none' do
          include_context 'with a foundational flow declaring coding_environment none'

          it 'uses the configured image' do
            expect(Ci::Workloads::RunWorkloadService)
              .to receive(:new).and_wrap_original do |method, **kwargs|
              workload_definition = kwargs[:workload_definition]
              expect(workload_definition.image).to eq(custom_image)
              method.call(**kwargs)
            end

            expect(execute).to be_success
          end

          context 'when agent-config.yml also has a setup_script' do
            before do
              allow(duo_config).to receive(:setup_script).and_return(['apt-get install -y curl'])
            end

            it 'keeps the configured image and fails early when the image has no curl', :aggregate_failures do
              expect(Ci::Workloads::RunWorkloadService)
                .to receive(:new).and_wrap_original do |method, **kwargs|
                workload_definition = kwargs[:workload_definition]
                install_command = workload_definition.commands.find { |cmd| cmd.include?('curl -fsSL') }

                expect(workload_definition.image).to eq(custom_image)
                expect(install_command).to include('command -v curl > /dev/null 2>&1 || {')
                expect(install_command).to include('This flow skips setup_script')
                expect(install_command).to include('The sandbox also needs srt, bubblewrap, socat, and ripgrep')
                method.call(**kwargs)
              end

              expect(execute).to be_success
            end
          end
        end
      end

      context 'when workflow already has an image specified' do
        let(:image) { 'workflow-specific-image:latest' }

        it 'prefers the workflow image over the configured image' do
          expect(Ci::Workloads::RunWorkloadService)
            .to receive(:new).and_wrap_original do |method, **kwargs|
            workload_definition = kwargs[:workload_definition]
            expect(workload_definition.image).to eq(image)
            method.call(**kwargs)
          end

          expect(execute).to be_success
        end
      end
    end

    context 'when .gitlab/duo/agent-config.yml exists but has no default_image' do
      before do
        allow(duo_config).to receive_messages(
          config_present?: true,
          reference_repository_path: nil,
          default_image: nil,
          id_tokens: nil,
          setup_script: nil,
          cache_config: nil,
          network_policy: nil,
          valid_format?: true
        )
      end

      let(:image) { nil }

      it 'falls back to the default image' do
        expect(Ci::Workloads::RunWorkloadService)
          .to receive(:new).and_wrap_original do |method, **kwargs|
          workload_definition = kwargs[:workload_definition]
          expect(workload_definition.image).to eq("registry.gitlab.com/#{described_class::IMAGE_PATH}")
          method.call(**kwargs)
        end

        expect(execute).to be_success
      end
    end
  end

  context 'when agent-config.yml is present but has invalid format' do
    let(:duo_config) { instance_double(::Gitlab::DuoAgentPlatform::Config) }
    let(:config_file) { ::Gitlab::DuoAgentPlatform::Config::CONFIG_FILE_NAME }

    before do
      allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(true)
      allow(maintainer).to receive(:allowed_to_use?).and_return(true)
      project.project_setting.update!(duo_features_enabled: true, duo_remote_flows_enabled: true)
      allow(::Gitlab::DuoAgentPlatform::Config).to receive(:new).with(project).and_return(duo_config)
      allow(duo_config).to receive_messages(
        config_present?: true,
        valid_format?: false,
        validation_errors: ["object property at `/imgae` is a disallowed additional property"]
      )
    end

    it 'returns an error with the validation errors in the message' do
      expect(execute).to be_error
      expect(execute.reason).to eq(:unprocessable_entity)
      expect(execute.message).to eq(
        "Invalid config file #{config_file} -> " \
          "object property at `/imgae` is a disallowed additional property"
      )
    end
  end

  context 'with image priority' do
    let(:workflow_image) { 'workflow-image:latest' }
    let(:config_image) { 'config-image:latest' }
    let(:duo_config) { instance_double(::Gitlab::DuoAgentPlatform::Config) }

    before do
      allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(true)
      allow(maintainer).to receive(:allowed_to_use?).and_return(true)
      project.project_setting.update!(duo_features_enabled: true, duo_remote_flows_enabled: true)
      allow(::Gitlab::DuoAgentPlatform::Config).to receive(:new).with(project).and_return(duo_config)
      allow(duo_config).to receive_messages(
        config_present?: true,
        reference_repository_path: nil,
        default_image: config_image,
        id_tokens: nil,
        setup_script: nil,
        cache_config: nil,
        network_policy: nil,
        valid_format?: true
      )
    end

    context 'when workflow image is present' do
      let(:image) { workflow_image }

      it 'uses the workflow image' do
        expect(Ci::Workloads::RunWorkloadService)
          .to receive(:new).and_wrap_original do |method, **kwargs|
          workload_definition = kwargs[:workload_definition]
          expect(workload_definition.image).to eq(workflow_image)
          method.call(**kwargs)
        end

        expect(execute).to be_success
      end
    end

    context 'when only config image is present' do
      let(:image) { nil }

      it 'uses the config image' do
        expect(Ci::Workloads::RunWorkloadService)
          .to receive(:new).and_wrap_original do |method, **kwargs|
          workload_definition = kwargs[:workload_definition]
          expect(workload_definition.image).to eq(config_image)
          method.call(**kwargs)
        end

        expect(execute).to be_success
      end
    end

    context 'when neither workflow nor config image are present' do
      let(:image) { nil }

      before do
        allow(duo_config).to receive_messages(
          default_image: nil,
          id_tokens: nil,
          setup_script: nil,
          cache_config: nil,
          network_policy: nil
        )
      end

      it 'uses the default image' do
        expect(Ci::Workloads::RunWorkloadService)
          .to receive(:new).and_wrap_original do |method, **kwargs|
          workload_definition = kwargs[:workload_definition]
          expect(workload_definition.image).to eq("registry.gitlab.com/#{described_class::IMAGE_PATH}")
          method.call(**kwargs)
        end

        expect(execute).to be_success
      end
    end
  end

  context 'with a GitLab-hosted-runner-only flow' do
    include_context 'with clean FoundationalFlow cache'

    let(:image) { 'workflow-image:latest' }
    let(:setup_script) { ['./project-setup.sh'] }
    let(:cache_config) { { 'paths' => ['node_modules'] } }
    let(:gitlab_hosted_runner_only) { true }
    let(:duo_config) { instance_double(::Gitlab::DuoAgentPlatform::Config) }
    let(:installed_duo_check) do
      %([ "$(which duo)" = "#{described_class::DUO_CLI_INSTALL_DIR}/duo" ] || ) +
        %({ echo "duo resolves to $(which duo), not #{described_class::DUO_CLI_INSTALL_DIR}/duo"; exit 1; })
    end

    let(:workflow) do
      create(:duo_workflows_workflow, user: maintainer, image: image,
        workflow_definition: 'gitlab_hosted_runner_test/v1', **container_params)
    end

    before do
      allow(::Ai::Catalog::FoundationalFlow).to receive(:fixed_items).and_wrap_original do |original|
        original.call + [{
          foundational_flow_reference: 'gitlab_hosted_runner_test/v1',
          display_name: 'GitLab-Hosted Runner Test',
          description: 'A test flow that runs only on GitLab-hosted runners',
          feature_maturity: 'ga',
          ai_feature: 'duo_agent_platform',
          agent_privileges: [::Ai::DuoWorkflows::Workflow::AgentPrivileges::READ_WRITE_FILES],
          triggers: [],
          gitlab_hosted_runner_only: gitlab_hosted_runner_only
        }]
      end
      allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(true)
      allow(maintainer).to receive(:allowed_to_use?).and_return(true)
      project.project_setting.update!(duo_features_enabled: true, duo_remote_flows_enabled: true)
      allow(::Gitlab::DuoAgentPlatform::Config).to receive(:new).with(project).and_return(duo_config)
      allow(duo_config).to receive_messages(
        config_present?: true,
        valid_format?: true,
        default_image: 'config-image:latest',
        id_tokens: nil,
        setup_script: setup_script,
        cache_config: cache_config,
        network_policy: nil,
        reference_repository_path: '/opt/duo/ref.git'
      )
      allow(Ci::Workloads::RunWorkloadService).to receive(:new).and_call_original
    end

    it 'uses the instance image, without the agent-config setup_script, cache or git_strategy',
      :aggregate_failures do
      expect(execute).to be_success

      expect(Ci::Workloads::RunWorkloadService).to have_received(:new) do |workload_definition:, **_kwargs|
        expect(workload_definition.image).to eq("registry.gitlab.com/#{described_class::IMAGE_PATH}")
        expect(workload_definition.cache).to be_nil
        expect(workload_definition.commands).not_to include(*setup_script)
        expect(workload_definition.variables[:GIT_STRATEGY]).not_to eq('empty')
        expect(workload_definition.variables).not_to have_key(:DUO_WORKFLOW_REFERENCE_REPOSITORY_PATH)
      end
    end

    it 'always installs the pinned duo binary and fails unless it is the one in PATH', :aggregate_failures do
      expect(execute).to be_success

      expect(Ci::Workloads::RunWorkloadService).to have_received(:new) do |workload_definition:, **_kwargs|
        commands = workload_definition.commands
        install_command = commands.find { |cmd| cmd.include?('curl -fsSL') }

        expect(install_command).to start_with('{ ')
        expect(install_command).not_to include('command -v duo')
        expect(install_command).to end_with('} || exit 1')
        expect(commands).to include(installed_duo_check)
        expect(commands).not_to include(%(which duo || echo "duo not in PATH"))
      end
    end

    context 'when duo_workflows_default_image_registry is configured' do
      before do
        stub_application_setting(duo_workflows_default_image_registry: 'registry.example.com')
      end

      it 'still uses the image from the GitLab registry' do
        expect(execute).to be_success

        expect(Ci::Workloads::RunWorkloadService).to have_received(:new) do |workload_definition:, **_kwargs|
          expect(workload_definition.image).to eq("registry.gitlab.com/#{described_class::IMAGE_PATH}")
        end
      end

      context 'when the flow is not GitLab-hosted-runner-only' do
        let(:gitlab_hosted_runner_only) { false }
        let(:image) { nil }

        before do
          allow(duo_config).to receive(:default_image).and_return(nil)
        end

        it 'uses the configured registry' do
          expect(execute).to be_success

          expect(Ci::Workloads::RunWorkloadService).to have_received(:new) do |workload_definition:, **_kwargs|
            expect(workload_definition.image).to eq("registry.example.com/#{described_class::IMAGE_PATH}")
          end
        end
      end
    end

    context 'when the flow is not GitLab-hosted-runner-only' do
      let(:gitlab_hosted_runner_only) { false }

      it 'keeps the workflow image, setup_script, cache, git_strategy and pre-installed duo', :aggregate_failures do
        expect(execute).to be_success

        expect(Ci::Workloads::RunWorkloadService).to have_received(:new) do |workload_definition:, **_kwargs|
          commands = workload_definition.commands

          expect(workload_definition.image).to eq(image)
          expect(workload_definition.cache).to eq(cache_config)
          expect(workload_definition.variables[:GIT_STRATEGY]).to eq('empty')
          expect(commands).to include(*setup_script)
          expect(commands.find { |cmd| cmd.include?('curl -fsSL') }).to start_with('command -v duo')
          expect(commands).to include(%(which duo || echo "duo not in PATH"))
          expect(commands).not_to include(installed_duo_check)
        end
      end
    end
  end

  describe 'flow versioning params' do
    let(:workflow) do
      create(:duo_workflows_workflow, user: maintainer, image: image, workflow_definition: 'developer/v1',
     **container_params)
    end

    before do
      allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(true)
      allow(maintainer).to receive(:allowed_to_use?).and_return(true)
      project.project_setting.update!(duo_features_enabled: true, duo_remote_flows_enabled: true)
    end

    context 'when routing params differ from stable workflow_definition' do
      let(:params) do
        super().merge(
          flow_config_id: 'developer_unstable',
          flow_config_schema_version: 'experimental',
          flow_version: '1.0.0'
        )
      end

      it 'uses stable identity for RunWorkloadService and routing value for DUO_WORKFLOW_DEFINITION' do
        expect(Ci::Workloads::RunWorkloadService).to receive(:new).and_wrap_original do |method, **kwargs|
          expect(kwargs[:duo_workflow_definition]).to eq('developer/v1')
          variables = kwargs[:workload_definition].variables
          expect(variables[:DUO_WORKFLOW_DEFINITION]).to eq('developer_unstable/experimental')
          expect(variables[:DUO_WORKFLOW_FLOW_CONFIG_ID]).to eq('developer_unstable')
          expect(variables[:DUO_WORKFLOW_FLOW_CONFIG_SCHEMA_VERSION]).to eq('experimental')
          expect(variables[:DUO_WORKFLOW_FLOW_VERSION]).to eq('1.0.0')
          method.call(**kwargs)
        end

        expect(execute).to be_success
      end
    end

    context 'when the session has a recorded flow' do
      let(:recorded) do
        { 'flow_id' => 'developer', 'schema_version' => 'v1', 'flow_version' => '3.1.0',
          'flow_version_constraint' => '^3.0.0' }
      end

      let(:workflow) do
        create(:duo_workflows_workflow, user: maintainer, image: image, workflow_definition: 'developer/v1',
          flow_metadata_json: recorded.to_json, **container_params)
      end

      let(:params) do
        super().merge(flow_config_id: 'developer', flow_config_schema_version: 'v1', flow_version: '^3.0.0')
      end

      it 'records the version the job starts with for its WebSocket token' do
        expect(execute).to be_success
        expect(::Gitlab::Json::SafeParser.parse(workflow.reload.flow_metadata_json))
          .to eq(recorded.merge('run_flow_version' => '^3.0.0'))
      end

      context 'when the job runs another flow' do
        let(:recorded) { super().merge('run_flow_version' => '^3.0.0') }
        let(:params) { super().merge(flow_config_id: 'developer_unstable') }

        it 'clears the recorded run version' do
          expect(execute).to be_success
          expect(::Gitlab::Json::SafeParser.parse(workflow.reload.flow_metadata_json))
            .to eq(recorded.except('run_flow_version'))
        end
      end
    end

    context 'when flow_config_id is blank (custom flow)' do
      let(:workflow) do
        create(:duo_workflows_workflow, user: maintainer, image: image,
          workflow_definition: 'ai_catalog_agent', **container_params)
      end

      it 'falls back to workflow_definition for DUO_WORKFLOW_DEFINITION' do
        expect(Ci::Workloads::RunWorkloadService).to receive(:new).and_wrap_original do |method, **kwargs|
          expect(kwargs[:duo_workflow_definition]).to eq('ai_catalog_agent')
          variables = kwargs[:workload_definition].variables
          expect(variables[:DUO_WORKFLOW_DEFINITION]).to eq('ai_catalog_agent')
          method.call(**kwargs)
        end

        expect(execute).to be_success
      end
    end
  end

  context 'for GITLAB_PROJECT_PATH' do
    before do
      allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(true)
      allow(maintainer).to receive(:allowed_to_use?).and_return(true)
      project.project_setting.update!(duo_features_enabled: true, duo_remote_flows_enabled: true)
    end

    it 'sets it to project full path' do
      expect(Ci::Workloads::RunWorkloadService)
        .to receive(:new).and_wrap_original do |method, **kwargs|
        variables = kwargs[:workload_definition].variables
        expect(variables[:GITLAB_PROJECT_PATH]).to eq(project.full_path)
        method.call(**kwargs)
      end

      expect(execute).to be_success
    end
  end

  context 'for GITLAB_URL' do
    before do
      allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(true)
      allow(maintainer).to receive(:allowed_to_use?).and_return(true)
      project.project_setting.update!(duo_features_enabled: true, duo_remote_flows_enabled: true)
    end

    it 'sets it to the instance URL so orbit-cli does not send GITLAB_TOKEN to gitlab.com' do
      expect(Ci::Workloads::RunWorkloadService)
        .to receive(:new).and_wrap_original do |method, **kwargs|
        variables = kwargs[:workload_definition].variables
        expect(variables[:GITLAB_URL]).to eq(Gitlab.config.gitlab.url)
        method.call(**kwargs)
      end

      expect(execute).to be_success
    end
  end

  context 'for DUO_WORKFLOW_METADATA' do
    before do
      allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(true)
      allow(maintainer).to receive(:allowed_to_use?).and_return(true)
      project.project_setting.update!(duo_features_enabled: true, duo_remote_flows_enabled: true)
    end

    shared_examples 'sets DUO_WORKFLOW_METADATA' do
      it 'merges modelMetadata into the passed metadata' do
        expect(Ci::Workloads::RunWorkloadService)
          .to receive(:new).and_wrap_original do |method, **kwargs|
          variables = kwargs[:workload_definition].variables
          expect(::Gitlab::Json.safe_parse(variables[:DUO_WORKFLOW_METADATA])).to eq(expected_metadata)
          method.call(**kwargs)
        end

        expect(execute).to be_success
      end
    end

    context 'when workflow_metadata is passed' do
      let(:expected_metadata) { { 'key' => 'val', 'modelMetadata' => nil } }

      it_behaves_like 'sets DUO_WORKFLOW_METADATA'
    end

    context 'when workflow_metadata is not passed' do
      let(:params) { super().except(:workflow_metadata) }
      let(:expected_metadata) { { 'modelMetadata' => nil } }

      it_behaves_like 'sets DUO_WORKFLOW_METADATA'
    end
  end

  shared_examples 'sets AGENT_PLATFORM_MODEL_METADATA' do
    it 'sets the correct model metadata' do
      expect(Ci::Workloads::RunWorkloadService)
        .to receive(:new).and_wrap_original do |method, **kwargs|
        variables = kwargs[:workload_definition].variables
        expect(variables[:AGENT_PLATFORM_MODEL_METADATA]).to eq(expected_model_metadata)
        method.call(**kwargs)
      end

      expect(execute).to be_success
    end
  end

  context 'for AGENT_PLATFORM_MODEL_METADATA' do
    include_context 'with mocked ::Ai::ModelSelection::FetchModelDefinitionsService'

    before do
      allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(true)
      allow(maintainer).to receive(:allowed_to_use?).and_return(true)
      project.project_setting.update!(duo_features_enabled: true, duo_remote_flows_enabled: true)
    end

    let(:model_definitions_service_response) do
      ServiceResponse.success(payload: {
        'models' => [],
        'unit_primitives' => [
          {
            'feature_setting' => 'duo_agent_platform',
            'default_models' => ['claude_sonnet_4_20250514'],
            'selectable_models' => %w[claude-3-7-sonnet-20250219 claude_sonnet_3_7_20250219]
          }
        ]
      })
    end

    context 'when self-hosted feature setting exists' do
      let(:expected_model_metadata) do
        {
          provider: 'openai',
          name: 'claude_3',
          endpoint: 'http://localhost:11434/v1',
          api_key: 'token',
          identifier: 'claude-3-7-sonnet-20250219'
        }.to_json
      end

      let_it_be(:model) do
        create(:ai_self_hosted_model, model: :claude_3, identifier: 'claude-3-7-sonnet-20250219')
      end

      let_it_be(:duo_agent_platform_feature_setting) do
        create(:ai_feature_setting, :duo_agent_platform, self_hosted_model: model)
      end

      it_behaves_like 'sets AGENT_PLATFORM_MODEL_METADATA'
    end

    context 'when instance level model selection exists' do
      let(:expected_model_metadata) do
        {
          provider: 'gitlab',
          feature_setting: 'duo_agent_platform',
          identifier: 'claude-3-7-sonnet-20250219'
        }.to_json
      end

      let_it_be(:duo_agent_platform_feature_setting) do
        create(:instance_model_selection_feature_setting, feature: :duo_agent_platform)
      end

      it_behaves_like 'sets AGENT_PLATFORM_MODEL_METADATA'
    end

    context 'when namespace level model selection exists', :saas do
      let(:expected_model_metadata) do
        {
          provider: 'gitlab',
          feature_setting: 'duo_agent_platform',
          identifier: 'claude_sonnet_3_7_20250219'
        }.to_json
      end

      let_it_be(:duo_agent_platform_feature_setting) do
        create(:ai_namespace_feature_setting,
          namespace: project.namespace,
          feature: :duo_agent_platform,
          offered_model_ref: "claude_sonnet_3_7_20250219")
      end

      it_behaves_like 'sets AGENT_PLATFORM_MODEL_METADATA'

      it 'fetches the model definitions once', :aggregate_failures do
        expect(::Ai::ModelSelection::ModelDefinitions).to receive(:fetch).once.and_call_original

        expect(execute).to be_success
      end

      context 'when AI Gateway no longer lists the pinned model' do
        let(:model_definitions_service_response) do
          ServiceResponse.success(payload: {
            'models' => [],
            'unit_primitives' => [
              {
                'feature_setting' => 'duo_agent_platform',
                'default_models' => ['claude_sonnet_4_20250514'],
                'selectable_models' => ['claude_sonnet_4_20250514']
              }
            ]
          })
        end

        let(:expected_model_metadata) do
          {
            provider: 'gitlab',
            feature_setting: 'duo_agent_platform',
            identifier: nil
          }.to_json
        end

        it_behaves_like 'sets AGENT_PLATFORM_MODEL_METADATA'
      end
    end

    context 'when no feature setting exists' do
      let(:expected_model_metadata) { nil }

      it_behaves_like 'sets AGENT_PLATFORM_MODEL_METADATA'
    end
  end

  shared_examples 'sets AGENT_PLATFORM_FEATURE_SETTING_NAME' do
    it 'sets the correct feature setting name' do
      expect(Ci::Workloads::RunWorkloadService)
        .to receive(:new).and_wrap_original do |method, **kwargs|
        variables = kwargs[:workload_definition].variables
        expect(variables[:AGENT_PLATFORM_FEATURE_SETTING_NAME]).to eq(expected_feature_setting_name)
        method.call(**kwargs)
      end

      expect(execute).to be_success
    end
  end

  context 'for AGENT_PLATFORM_FEATURE_SETTING_NAME' do
    include_context 'with mocked ::Ai::ModelSelection::FetchModelDefinitionsService'

    before do
      allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(true)
      allow(maintainer).to receive(:allowed_to_use?).and_return(true)
      project.project_setting.update!(duo_features_enabled: true, duo_remote_flows_enabled: true)
    end

    context 'when self-hosted feature setting exists' do
      let(:expected_feature_setting_name) { 'duo_agent_platform' }

      let_it_be(:model) do
        create(:ai_self_hosted_model, model: :claude_3, identifier: 'claude-3-7-sonnet-20250219')
      end

      let_it_be(:duo_agent_platform_feature_setting) do
        create(:ai_feature_setting, :duo_agent_platform, self_hosted_model: model)
      end

      it_behaves_like 'sets AGENT_PLATFORM_FEATURE_SETTING_NAME'
    end

    context 'when instance level model selection exists' do
      let(:expected_feature_setting_name) { 'duo_agent_platform' }

      let_it_be(:duo_agent_platform_feature_setting) do
        create(:instance_model_selection_feature_setting, feature: :duo_agent_platform)
      end

      it_behaves_like 'sets AGENT_PLATFORM_FEATURE_SETTING_NAME'
    end

    context 'when namespace level model selection exists', :saas do
      let(:expected_feature_setting_name) { 'duo_agent_platform' }

      let_it_be(:duo_agent_platform_feature_setting) do
        create(:ai_namespace_feature_setting,
          namespace: project.namespace,
          feature: :duo_agent_platform,
          offered_model_ref: "claude_sonnet_3_7_20250219")
      end

      it_behaves_like 'sets AGENT_PLATFORM_FEATURE_SETTING_NAME'
    end

    context 'when feature setting is for review_merge_request', :saas do
      let(:expected_feature_setting_name) { 'review_merge_request' }

      let_it_be(:review_merge_request_feature_setting) do
        create(:ai_namespace_feature_setting,
          namespace: project.namespace,
          feature: :review_merge_request,
          offered_model_ref: "claude_sonnet_3_7")
      end

      let(:duo_agent_platform_feature_setting) { review_merge_request_feature_setting }

      it_behaves_like 'sets AGENT_PLATFORM_FEATURE_SETTING_NAME'
    end

    context 'when no feature setting exists' do
      let(:expected_feature_setting_name) { 'duo_agent_platform' }

      it_behaves_like 'sets AGENT_PLATFORM_FEATURE_SETTING_NAME'
    end
  end

  context 'for LANGSMITH_TRACE' do
    before do
      allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(true)
      allow(maintainer).to receive(:allowed_to_use?).and_return(true)
      project.project_setting.update!(duo_features_enabled: true, duo_remote_flows_enabled: true)
    end

    context 'when langsmith_trace param is present' do
      let(:params) { super().merge(langsmith_trace: 'trace-id-123') }

      it 'sets LANGSMITH_TRACE variable' do
        expect(Ci::Workloads::RunWorkloadService)
          .to receive(:new).and_wrap_original do |method, **kwargs|
          variables = kwargs[:workload_definition].variables
          expect(variables[:LANGSMITH_TRACE]).to eq('trace-id-123')
          method.call(**kwargs)
        end

        expect(execute).to be_success
      end
    end

    context 'when langsmith_trace param is not present' do
      it 'does not set LANGSMITH_TRACE variable' do
        expect(Ci::Workloads::RunWorkloadService)
          .to receive(:new).and_wrap_original do |method, **kwargs|
          variables = kwargs[:workload_definition].variables
          expect(variables).not_to have_key(:LANGSMITH_TRACE)
          method.call(**kwargs)
        end

        expect(execute).to be_success
      end
    end
  end

  context 'for suspendable environment configuration' do
    before_all do
      project.project_setting.update!(duo_features_enabled: true, duo_remote_flows_enabled: true)
    end

    before do
      allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(true)
      allow(maintainer).to receive(:allowed_to_use?).and_return(true)
    end

    context 'when suspendable_environment_for_dap is enabled for the project' do
      before do
        stub_feature_flags(suspendable_environment_for_dap: project)
      end

      it 'suspends only on failure and allows the suspend-on-input exit code', :aggregate_failures do
        expect_workload_definition do |workload_definition|
          expect(workload_definition.suspend_on_success).to be(false)
          expect(workload_definition.suspend_on_failure).to be(true)
          expect(workload_definition.allow_failure_exit_codes).to eq([75])
          expect(workload_definition.variables[:DUO_SUSPEND_ON_INPUT_EXIT_CODE]).to eq('75')
          expect(workload_definition.tags).to eq([::Ai::DuoWorkflows::Workflow::SUSPENDABLE_WORKLOAD_TAG])
        end

        expect(execute).to be_success
      end

      it 'keeps the suspend-on-input exit code inside the sandbox' do
        expect_workload_definition do |workload_definition|
          expect(workload_definition.commands.join("\n"))
            .to include('DUO_SUSPEND_ON_INPUT_EXIT_CODE="$DUO_SUSPEND_ON_INPUT_EXIT_CODE"')
        end

        expect(execute).to be_success
      end

      context 'when dap_dynamic_suspension is disabled' do
        before do
          stub_feature_flags(dap_dynamic_suspension: false)
        end

        it 'suspends the workload on success and on failure', :aggregate_failures do
          expect_workload_definition do |workload_definition|
            expect(workload_definition.suspend_on_success).to be(true)
            expect(workload_definition.suspend_on_failure).to be(true)
            expect(workload_definition.allow_failure_exit_codes).to be_nil
            expect(workload_definition.variables).not_to have_key(:DUO_SUSPEND_ON_INPUT_EXIT_CODE)
            expect(workload_definition.tags).to eq([::Ai::DuoWorkflows::Workflow::SUSPENDABLE_WORKLOAD_TAG])
          end

          expect(execute).to be_success
        end
      end

      context 'when suspendable_workload_tag_for_dap is disabled' do
        before do
          stub_feature_flags(suspendable_workload_tag_for_dap: false)
        end

        it 'does not suspend a workload routed to the default workload tag', :aggregate_failures do
          expect_workload_definition do |workload_definition|
            expect(workload_definition.suspend_on_success).to be(false)
            expect(workload_definition.suspend_on_failure).to be(false)
            expect(workload_definition.runtime_environment_key).to be_nil
            expect(workload_definition.allow_failure_exit_codes).to be_nil
            expect(workload_definition.variables).not_to have_key(:DUO_SUSPEND_ON_INPUT_EXIT_CODE)
            expect(workload_definition.tags).to eq([::Ai::DuoWorkflows::Workflow::WORKLOAD_TAG])
          end

          expect(execute).to be_success
        end
      end
    end

    context 'when suspendable_environment_for_dap is disabled' do
      before do
        stub_feature_flags(suspendable_environment_for_dap: false)
      end

      it 'does not suspend the workload', :aggregate_failures do
        expect_workload_definition do |workload_definition|
          expect(workload_definition.suspend_on_success).to be(false)
          expect(workload_definition.suspend_on_failure).to be(false)
          expect(workload_definition.runtime_environment_key).to be_nil
          expect(workload_definition.allow_failure_exit_codes).to be_nil
          expect(workload_definition.variables).not_to have_key(:DUO_SUSPEND_ON_INPUT_EXIT_CODE)
        end

        expect(execute).to be_success
      end

      it 'keeps the suspendable workload tag while suspendable_workload_tag_for_dap is enabled' do
        expect_workload_definition do |workload_definition|
          expect(workload_definition.tags).to eq([::Ai::DuoWorkflows::Workflow::SUSPENDABLE_WORKLOAD_TAG])
        end

        expect(execute).to be_success
      end

      context 'when suspendable_workload_tag_for_dap is disabled' do
        before do
          stub_feature_flags(suspendable_workload_tag_for_dap: false)
        end

        it 'does not suspend and uses the default workload tag' do
          expect_workload_definition do |workload_definition|
            expect(workload_definition.suspend_on_success).to be(false)
            expect(workload_definition.suspend_on_failure).to be(false)
            expect(workload_definition.tags).to eq([::Ai::DuoWorkflows::Workflow::WORKLOAD_TAG])
          end

          expect(execute).to be_success
        end
      end
    end

    it 'does not set a runtime_environment_key' do
      expect_workload_definition do |workload_definition|
        expect(workload_definition.runtime_environment_key).to be_nil
      end

      expect(execute).to be_success
    end

    private

    def expect_workload_definition
      expect(Ci::Workloads::RunWorkloadService)
        .to receive(:new).and_wrap_original do |method, **kwargs|
        yield(kwargs[:workload_definition])
        method.call(**kwargs)
      end
    end
  end

  shared_examples 'sets DUO_WORKFLOW_SERVICE_SERVER' do
    it 'sets the correct service server URL' do
      expect(Ci::Workloads::RunWorkloadService)
        .to receive(:new).and_wrap_original do |method, **kwargs|
        variables = kwargs[:workload_definition].variables
        expect(variables[:DUO_WORKFLOW_SERVICE_SERVER]).to eq(expected_service_server_url)
        method.call(**kwargs)
      end

      expect(execute).to be_success
    end
  end

  context 'for DUO_WORKFLOW_SERVICE_SERVER' do
    include_context 'with mocked ::Ai::ModelSelection::FetchModelDefinitionsService'

    let(:cloud_connector_url) { 'cloud.staging.gitlab.com:443' }
    let(:self_hosted_url) { 'self-hosted-dap-service-url:50052' }

    before do
      allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(true)
      allow(maintainer).to receive(:allowed_to_use?).and_return(true)
      project.project_setting.update!(duo_features_enabled: true, duo_remote_flows_enabled: true)
      allow(Gitlab::DuoWorkflow::Client).to receive_messages(self_hosted_url: self_hosted_url,
        cloud_connected_url: cloud_connector_url)
    end

    context 'when self-hosted feature setting exists' do
      let(:expected_service_server_url) { self_hosted_url }

      let_it_be(:model) do
        create(:ai_self_hosted_model, model: :claude_3, identifier: 'claude-3-7-sonnet-20250219')
      end

      let_it_be(:duo_agent_platform_feature_setting) do
        create(:ai_feature_setting, :duo_agent_platform, self_hosted_model: model)
      end

      it_behaves_like 'sets DUO_WORKFLOW_SERVICE_SERVER'
    end

    context 'when instance level model selection exists' do
      let(:expected_service_server_url) { cloud_connector_url }

      let_it_be(:duo_agent_platform_feature_setting) do
        create(:instance_model_selection_feature_setting, feature: :duo_agent_platform)
      end

      it_behaves_like 'sets DUO_WORKFLOW_SERVICE_SERVER'
    end

    context 'when namespace level model selection exists', :saas do
      let(:expected_service_server_url) { cloud_connector_url }

      let_it_be(:duo_agent_platform_feature_setting) do
        create(:ai_namespace_feature_setting,
          namespace: project.namespace,
          feature: :duo_agent_platform,
          offered_model_ref: "claude_sonnet_3_7_20250219")
      end

      it_behaves_like 'sets DUO_WORKFLOW_SERVICE_SERVER'
    end

    context 'when no feature setting exists' do
      let(:expected_service_server_url) { cloud_connector_url }

      it_behaves_like 'sets DUO_WORKFLOW_SERVICE_SERVER'
    end
  end

  context 'with setup_script configuration' do
    let(:duo_config) { instance_double(::Gitlab::DuoAgentPlatform::Config) }
    let(:sandbox) { instance_double(::Gitlab::DuoWorkflow::Sandbox) }
    let(:glab_setup) { instance_double(::Gitlab::DuoWorkflow::GlabSetup) }
    let(:orbit_setup) { instance_double(::Gitlab::DuoWorkflow::OrbitSetup) }
    let(:sandbox_setup_commands) { ["mkdir -p #{::Gitlab::DuoWorkflow::Sandbox::SANDBOX_SYSTEM_DIR}"] }
    let(:setup_commands) { ['npm install', 'npm run build', 'npm test'] }
    let(:shared_main_commands) do
      [
        'git -C "$CI_PROJECT_DIR" remote set-url origin ' \
          '"${DUO_WORKFLOW_GIT_HTTP_BASE_URL%/}/${GITLAB_PROJECT_PATH}.git"',
        'cd "$CI_PROJECT_DIR"',
        'git config remote.origin.fetch "+refs/heads/*:refs/remotes/origin/*"',
        'git checkout -B "${DUO_WORKFLOW_SOURCE_BRANCH:-$CI_DEFAULT_BRANCH}"',
        'git fetch --no-tags origin ' \
          '"+refs/heads/${CI_DEFAULT_BRANCH}:refs/remotes/origin/${CI_DEFAULT_BRANCH}" || true',
        %(echo $DUO_WORKFLOW_DEFINITION),
        %(echo $DUO_WORKFLOW_FLOW_CONFIG_ID),
        %(echo $DUO_WORKFLOW_FLOW_VERSION),
        %(echo $DUO_WORKFLOW_GOAL),
        %(echo $DUO_WORKFLOW_SOURCE_BRANCH),
        %(echo $DUO_WORKFLOW_FLOW_CONFIG),
        %(echo $DUO_WORKFLOW_FLOW_CONFIG_SCHEMA_VERSION),
        %(echo Starting Workflow #{workflow.id})
      ]
    end

    let(:cli_install_commands) do
      [
        a_string_including(
          "command -v duo",
          described_class::DUO_CLI_REGISTRY_BASE_URL,
          described_class::DUO_CLI_PROJECT_ID,
          "/packages/generic/duo-cli/#{duo_cli_version}",
          "curl -fsSL",
          described_class::DUO_CLI_INSTALL_DIR,
          "chmod +x",
          "Unsupported architecture",
          "} || exit 1"
        ),
        %(which duo || echo "duo not in PATH"),
        %(duo --version || echo "duo version check failed")
      ]
    end

    let(:glab_setup_commands) do
      %w[
        __glab_install__
        __glab_path_export__
        __glab_which__
        __glab_version__
        __glab_config_mkdir__
        __glab_config_write__
        __glab_config_chmod__
      ]
    end

    let(:sandbox_env_vars) do
      {
        NPM_CONFIG_CACHE: "/tmp/.npm-cache",
        GITLAB_LSP_STORAGE_DIR: "/tmp"
      }
    end

    let(:wrapped_commands) do
      [
        %(if which srt > /dev/null; then),
        %(  echo "SRT found, creating config..."),
        %(  srt --settings /tmp/srt-settings.json #{duo_cli_command}),
        %(fi)
      ]
    end

    let(:duo_cli_command) { %(duo run --existing-session-id #{workflow.id} --connection-type websocket) }

    before do
      allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(true)
      allow(maintainer).to receive(:allowed_to_use?).and_return(true)
      project.project_setting.update!(duo_features_enabled: true, duo_remote_flows_enabled: true)
      allow(::Gitlab::DuoAgentPlatform::Config).to receive(:new).with(project).and_return(duo_config)
      allow(duo_config).to receive_messages(
        config_present?: true,
        reference_repository_path: nil,
        default_image: nil,
        id_tokens: nil,
        cache_config: nil
      )
      allow(::Gitlab::DuoWorkflow::Sandbox).to receive(:new).and_return(sandbox)
      allow(sandbox).to receive_messages(
        setup_sandbox_commands: sandbox_setup_commands,
        environment_variables: sandbox_env_vars
      )
      allow(sandbox).to receive(:wrap_command).with(duo_cli_command).and_return(wrapped_commands)
      allow(::Gitlab::DuoWorkflow::GlabSetup).to receive(:new).and_return(glab_setup)
      allow(glab_setup).to receive(:commands).and_return(glab_setup_commands)
      allow(::Gitlab::DuoWorkflow::OrbitSetup).to receive(:new).and_return(orbit_setup)
      allow(orbit_setup).to receive(:commands).and_return([])
    end

    context 'when setup_script is present' do
      before do
        allow(duo_config).to receive_messages(
          setup_script: setup_commands,
          valid_format?: true
        )
      end

      it 'prepends setup_script commands to the main commands' do
        allow(Ci::Workloads::RunWorkloadService).to receive(:new).and_call_original

        expect(execute).to be_success

        expect(Ci::Workloads::RunWorkloadService).to have_received(:new) do |workload_definition:, **_kwargs|
          expect(workload_definition.commands).to match(
            sandbox_setup_commands + setup_commands + shared_main_commands +
              cli_install_commands + glab_setup_commands + wrapped_commands
          )
        end

        expect(execute).to be_success
      end
    end

    context 'when setup_script is not present' do
      before do
        allow(duo_config).to receive_messages(setup_script: nil, valid_format?: true)
        allow(Ci::Workloads::RunWorkloadService).to receive(:new).and_call_original
      end

      it 'uses only the main commands' do
        expect(execute).to be_success

        expect(Ci::Workloads::RunWorkloadService).to have_received(:new) do |workload_definition:, **_kwargs|
          expect(workload_definition.commands).to match(
            sandbox_setup_commands + shared_main_commands +
              cli_install_commands + glab_setup_commands + wrapped_commands
          )
        end

        expect(execute).to be_success
      end
    end

    context 'when setup_script is empty array' do
      before do
        allow(duo_config).to receive_messages(setup_script: [], valid_format?: true)
      end

      it 'does not prepend any commands' do
        expect(Ci::Workloads::RunWorkloadService).to receive(:new) do |workload_definition:, **_kwargs|
          commands = workload_definition.commands

          # Should start with main commands
          expect(commands.first).to eq(shared_main_commands.first)
          expect(commands.size).to eq(shared_main_commands.size + cli_install_commands.size +
                                      glab_setup_commands.size + wrapped_commands.size)
        end.and_call_original

        expect(execute).to be_success
      end
    end

    context 'when setup_script has a single command' do
      before do
        allow(duo_config).to receive_messages(setup_script: ['bundle install'], valid_format?: true)
      end

      it 'prepends the single command' do
        expect(Ci::Workloads::RunWorkloadService).to receive(:new) do |workload_definition:, **_kwargs|
          commands = workload_definition.commands

          expect(commands[0]).to eq('bundle install')
          expect(commands[1]).to eq(shared_main_commands.first)
          expect(commands.size).to eq(1 + shared_main_commands.size + cli_install_commands.size +
                                      glab_setup_commands.size + wrapped_commands.size)
        end.and_call_original

        expect(execute).to be_success
      end
    end

    context 'with the duo-cli install command' do
      before do
        allow(duo_config).to receive_messages(setup_script: nil, valid_format?: true)
        allow(Ci::Workloads::RunWorkloadService).to receive(:new).and_call_original
      end

      it 'downloads the binary for the runner platform from the package registry', :aggregate_failures do
        expect(execute).to be_success

        expect(Ci::Workloads::RunWorkloadService).to have_received(:new) do |workload_definition:, **_kwargs|
          install_command = workload_definition.commands.find { |cmd| cmd.include?('curl -fsSL') }

          expect(install_command).to be_present
          expect(install_command).to include(described_class::DUO_CLI_REGISTRY_BASE_URL)
          expect(install_command).to include(described_class::DUO_CLI_PROJECT_ID)
          expect(install_command).to include("/packages/generic/duo-cli/#{duo_cli_version}")
          expect(install_command).to include(described_class::DUO_CLI_INSTALL_DIR)
          expect(install_command).to include("chmod +x")
          expect(install_command).to end_with("} || exit 1")
          expect(install_command).to include("uname -s")
          expect(install_command).to include("uname -m")
          expect(install_command).to include("x86_64|amd64")
          expect(install_command).to include("arm64|aarch64")
          expect(install_command).to include("Unsupported architecture")
          expect(install_command).to include("curl is required to download duo-cli")
          expect(install_command).not_to include("This flow skips setup_script")
          expect(install_command).not_to include("The sandbox also needs")
          expect(workload_definition.commands).to include(%(duo --version || echo "duo version check failed"))
        end
      end
    end

    context 'with sandbox integration' do
      before do
        allow(duo_config).to receive(:setup_script).and_return(nil)
      end

      shared_examples 'sandbox enabled behavior' do
        let(:duo_workflow_service_url) { 'https://duo-workflow-service.example.com:443' }

        let(:sandbox_env_vars) do
          {
            NPM_CONFIG_CACHE: "/tmp/.npm-cache",
            GITLAB_LSP_STORAGE_DIR: "/tmp"
          }
        end

        let(:duo_config) { ::Gitlab::DuoAgentPlatform::Config.new(project) }

        before do
          allow(Gitlab::DuoWorkflow::Client).to receive(:url_for).and_return(duo_workflow_service_url)
          allow(sandbox).to receive(:wrap_command).with(duo_cli_command).and_return(wrapped_commands)
          allow(sandbox).to receive(:environment_variables).and_return(sandbox_env_vars)
          expect_next_instance_of(::Ai::DuoWorkflows::StartWorkflowService) do |instance|
            allow(instance).to receive_messages(base_variables: { var1: 1 }, git_environment_variables: { var2: 1 },
              token_variables: { var3: 3 })
          end
        end

        it 'creates sandbox instance with correct parameters' do
          execute

          expect(::Gitlab::DuoWorkflow::Sandbox).to have_received(:new).with(
            current_user: maintainer,
            duo_workflow_service_url: duo_workflow_service_url,
            duo_config: duo_config,
            project: project,
            unmask_env_variables: [:var1, :var2, :var3]
          )
        end

        it 'wraps executor command with sandbox' do
          allow(Ci::Workloads::RunWorkloadService).to receive(:new).and_call_original

          expect(execute).to be_success

          expect(sandbox).to have_received(:wrap_command).with(duo_cli_command)
          expect(Ci::Workloads::RunWorkloadService).to have_received(:new) do |workload_definition:, **_kwargs|
            commands = workload_definition.commands
            expect(commands).to include(*wrapped_commands)
          end
        end

        it 'includes sandbox environment variables' do
          allow(Ci::Workloads::RunWorkloadService).to receive(:new).and_call_original

          expect(execute).to be_success

          expect(sandbox).to have_received(:environment_variables)
          expect(Ci::Workloads::RunWorkloadService).to have_received(:new) do |workload_definition:, **_kwargs|
            variables = workload_definition.variables
            expect(variables[:NPM_CONFIG_CACHE]).to eq("/tmp/.npm-cache")
            expect(variables[:GITLAB_LSP_STORAGE_DIR]).to eq("/tmp")
          end
        end

        it 'combines setup_sandbox_commands, setup_script, main commands, CLI install, and wrapped executor commands' do
          allow(duo_config).to receive(:setup_script).and_return(['npm install'])
          allow(Ci::Workloads::RunWorkloadService).to receive(:new).and_call_original

          expect(execute).to be_success

          # setup_sandbox_commands
          expect(Ci::Workloads::RunWorkloadService).to have_received(:new) do |workload_definition:, **_kwargs|
            commands = workload_definition.commands
            expect(commands[0]).to eq(sandbox_setup_commands[0])
            expect(commands[1]).to eq('npm install')
            expect(commands[2..14]).to eq(shared_main_commands)
            expect(commands[15..17]).to match(cli_install_commands)
            expect(commands[18..24]).to eq(glab_setup_commands)
            expect(commands[25..]).to eq(wrapped_commands)
            expect(workload_definition.image).to eq(expected_image)
          end
        end

        it 'inserts orbit commands between glab setup and wrapped commands when orbit is enabled',
          :aggregate_failures do
          orbit_cmds = %w[__orbit_install__ __orbit_index__ __orbit_skill__]
          allow(orbit_setup).to receive(:commands).and_return(orbit_cmds)
          allow(duo_config).to receive(:setup_script).and_return(['npm install'])
          allow(Ci::Workloads::RunWorkloadService).to receive(:new).and_call_original

          expect(execute).to be_success

          expect(Ci::Workloads::RunWorkloadService).to have_received(:new) do |workload_definition:, **_kwargs|
            commands = workload_definition.commands
            glab_end = commands.index(glab_setup_commands.last)
            orbit_start = commands.index(orbit_cmds.first)
            wrapped_start = commands.index(wrapped_commands.first)

            expect(orbit_start).to eq(glab_end + 1)
            expect(wrapped_start).to eq(orbit_start + orbit_cmds.size)
          end
        end
      end

      context 'when sandbox is enabled with no custom image' do
        let(:image) { nil }
        let(:expected_image) { "registry.gitlab.com/#{described_class::IMAGE_PATH}" }

        it_behaves_like 'sandbox enabled behavior'
      end

      context 'when sandbox is enabled with custom image' do
        let(:image) { "custom-image:latest" }
        let(:expected_image) { "custom-image:latest" }

        include_examples 'sandbox enabled behavior'
      end
    end

    context 'when Orbit setup returns commands' do
      let(:orbit_commands) { %w[__orbit_install__ __orbit_index__ __orbit_skill__] }

      before do
        allow(duo_config).to receive_messages(setup_script: nil, valid_format?: true)
        allow(orbit_setup).to receive(:commands).and_return(orbit_commands)
        allow(Ci::Workloads::RunWorkloadService).to receive(:new).and_call_original
      end

      it 'builds Orbit setup for a workload with a checkout' do
        execute

        expect(::Gitlab::DuoWorkflow::OrbitSetup).to have_received(:new)
          .with(current_user: workflow.user, checkout: true)
      end

      it 'includes orbit commands between glab setup and wrapped commands', :aggregate_failures do
        expect(execute).to be_success

        expect(Ci::Workloads::RunWorkloadService).to have_received(:new) do |workload_definition:, **_kwargs|
          commands = workload_definition.commands
          glab_end = commands.index(glab_setup_commands.last)
          orbit_start = commands.index(orbit_commands.first)
          wrapped_start = commands.index(wrapped_commands.first)

          expect(orbit_start).to eq(glab_end + 1)
          expect(wrapped_start).to eq(orbit_start + orbit_commands.size)
        end
      end
    end

    context 'when Orbit setup returns no commands' do
      before do
        allow(duo_config).to receive_messages(setup_script: nil, valid_format?: true)
        allow(orbit_setup).to receive(:commands).and_return([])
        allow(Ci::Workloads::RunWorkloadService).to receive(:new).and_call_original
      end

      it 'does not include orbit commands' do
        expect(execute).to be_success

        expect(Ci::Workloads::RunWorkloadService).to have_received(:new) do |workload_definition:, **_kwargs|
          commands = workload_definition.commands
          expect(commands).not_to include('__orbit_install__')
        end
      end
    end
  end

  context 'with cache configuration' do
    let(:duo_config) { instance_double(::Gitlab::DuoAgentPlatform::Config) }

    before do
      allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(true)
      allow(maintainer).to receive(:allowed_to_use?).and_return(true)
      project.project_setting.update!(duo_features_enabled: true, duo_remote_flows_enabled: true)
      allow(::Gitlab::DuoAgentPlatform::Config).to receive(:new).with(project).and_return(duo_config)
      allow(duo_config).to receive_messages(
        config_present?: true,
        reference_repository_path: nil,
        default_image: nil,
        id_tokens: nil,
        setup_script: nil,
        network_policy: nil
      )
    end

    context 'when cache config with file-based key is present' do
      let(:cache_config) do
        {
          'key' => { 'files' => ['package.json', 'package-lock.json'] },
          'paths' => ['node_modules', '.npm']
        }
      end

      before do
        allow(duo_config).to receive_messages(cache_config: cache_config, valid_format?: true)
      end

      it 'passes cache configuration to workload definition' do
        expect(Ci::Workloads::RunWorkloadService).to receive(:new) do |workload_definition:, **_kwargs|
          expect(workload_definition.cache).to eq(cache_config)
        end.and_call_original

        expect(execute).to be_success
      end
    end

    context 'when cache config with string key is present' do
      let(:cache_config) do
        {
          'key' => 'my-cache-key',
          'paths' => ['vendor/bundle']
        }
      end

      before do
        allow(duo_config).to receive_messages(cache_config: cache_config, valid_format?: true)
      end

      it 'passes cache configuration to workload definition' do
        expect(Ci::Workloads::RunWorkloadService).to receive(:new) do |workload_definition:, **_kwargs|
          expect(workload_definition.cache).to eq(cache_config)
        end.and_call_original

        expect(execute).to be_success
      end
    end

    context 'when cache config with file key and prefix is present' do
      let(:cache_config) do
        {
          'key' => {
            'files' => ['Gemfile.lock'],
            'prefix' => 'rspec'
          },
          'paths' => ['vendor/ruby']
        }
      end

      before do
        allow(duo_config).to receive_messages(cache_config: cache_config, valid_format?: true)
      end

      it 'passes cache configuration with prefix to workload definition' do
        expect(Ci::Workloads::RunWorkloadService).to receive(:new) do |workload_definition:, **_kwargs|
          expect(workload_definition.cache).to eq(cache_config)
        end.and_call_original

        expect(execute).to be_success
      end
    end

    context 'when cache config with only paths (no key) is present' do
      let(:cache_config) do
        {
          'paths' => ['node_modules']
        }
      end

      before do
        allow(duo_config).to receive_messages(cache_config: cache_config, valid_format?: true)
      end

      it 'passes cache configuration without key to workload definition' do
        expect(Ci::Workloads::RunWorkloadService).to receive(:new) do |workload_definition:, **_kwargs|
          expect(workload_definition.cache).to eq(cache_config)
        end.and_call_original

        expect(execute).to be_success
      end
    end

    context 'when cache config is not present' do
      before do
        allow(duo_config).to receive_messages(cache_config: nil, valid_format?: true)
      end

      it 'does not set cache on workload definition' do
        expect(Ci::Workloads::RunWorkloadService).to receive(:new) do |workload_definition:, **_kwargs|
          # Cache should not be set when config returns nil
          expect(workload_definition.cache).to be_nil
        end.and_call_original

        expect(execute).to be_success
      end
    end
  end

  context 'with id_tokens configuration' do
    let(:duo_config) { instance_double(::Gitlab::DuoAgentPlatform::Config) }

    before do
      allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(true)
      allow(maintainer).to receive(:allowed_to_use?).and_return(true)
      project.project_setting.update!(duo_features_enabled: true, duo_remote_flows_enabled: true)
      allow(::Gitlab::DuoAgentPlatform::Config).to receive(:new).with(project).and_return(duo_config)
      allow(duo_config).to receive_messages(
        config_present?: true,
        reference_repository_path: nil,
        default_image: nil,
        setup_script: nil,
        cache_config: nil,
        network_policy: nil,
        valid_format?: true
      )
    end

    context 'when id_tokens are present' do
      let(:id_tokens) do
        {
          'SIGSTORE_ID_TOKEN' => { 'aud' => 'sigstore' },
          'VAULT_ID_TOKEN' => { 'aud' => ['https://vault.example.com'] }
        }
      end

      before do
        allow(duo_config).to receive(:id_tokens).and_return(id_tokens)
      end

      it 'passes id_tokens to the workload definition' do
        expect(Ci::Workloads::RunWorkloadService).to receive(:new).and_wrap_original do |method, **kwargs|
          expect(kwargs[:workload_definition].id_tokens).to eq(id_tokens)
          method.call(**kwargs)
        end

        expect(execute).to be_success
      end

      it 'allowlists id_token variable names so they survive the sandbox env reset' do
        expect(::Gitlab::DuoWorkflow::Sandbox).to receive(:new).and_wrap_original do |method, **kwargs|
          expect(kwargs[:unmask_env_variables]).to include('SIGSTORE_ID_TOKEN', 'VAULT_ID_TOKEN')
          method.call(**kwargs)
        end

        expect(execute).to be_success
      end
    end

    context 'when the flow has variables' do
      let_it_be(:flow_consumer) { create(:ai_catalog_item_consumer, :for_flow, project: project) }
      let_it_be(:flow_variable) do
        create(:ai_catalog_item_consumer_variable, item_consumer: flow_consumer, key: 'FLOW_API_TOKEN')
      end

      let(:workflow) do
        create(:duo_workflows_workflow, user: maintainer, project: project, ai_catalog_item: flow_consumer.item)
      end

      before do
        allow(duo_config).to receive(:id_tokens).and_return(nil)
      end

      it 'allowlists the flow variable keys so they survive the sandbox env reset' do
        expect(::Gitlab::DuoWorkflow::Sandbox).to receive(:new).and_wrap_original do |method, **kwargs|
          expect(kwargs[:unmask_env_variables]).to include(:FLOW_API_TOKEN)
          method.call(**kwargs)
        end

        expect(execute).to be_success
      end

      context 'when the feature flag is disabled' do
        before do
          stub_feature_flags(ai_catalog_flow_variables: false)
        end

        it 'does not allowlist the flow variable keys' do
          expect(::Gitlab::DuoWorkflow::Sandbox).to receive(:new).and_wrap_original do |method, **kwargs|
            expect(kwargs[:unmask_env_variables]).not_to include(:FLOW_API_TOKEN)
            method.call(**kwargs)
          end

          expect(execute).to be_success
        end
      end
    end

    context 'when id_tokens are not present' do
      before do
        allow(duo_config).to receive(:id_tokens).and_return(nil)
      end

      it 'does not set id_tokens on the workload definition' do
        expect(Ci::Workloads::RunWorkloadService).to receive(:new).and_wrap_original do |method, **kwargs|
          expect(kwargs[:workload_definition].id_tokens).to be_nil
          method.call(**kwargs)
        end

        expect(execute).to be_success
      end
    end
  end

  context 'when agent-config.yml declares id_tokens (end-to-end)' do
    let(:duo_config) { ::Gitlab::DuoAgentPlatform::Config.new(project) }
    let(:image) { nil }
    let(:agent_config_yaml) do
      <<~YAML
        id_tokens:
          SIGSTORE_ID_TOKEN:
            aud: sigstore
      YAML
    end

    before do
      allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(true)
      allow(maintainer).to receive(:allowed_to_use?).and_return(true)
      project.project_setting.update!(duo_features_enabled: true, duo_remote_flows_enabled: true)
      allow(project.repository).to receive(:blob_at).and_call_original
      allow(project.repository).to receive(:blob_at)
        .with(project.default_branch, ::Gitlab::DuoAgentPlatform::Config::CONFIG_FILE_NAME, limit: anything)
        .and_return(fake_blob(path: ::Gitlab::DuoAgentPlatform::Config::CONFIG_FILE_NAME, data: agent_config_yaml))
      # Instantiate the real Config only after the blob stub is in place, since
      # Config reads the agent-config.yml blob in its constructor.
      allow(::Gitlab::DuoAgentPlatform::Config).to receive(:new).with(project).and_return(duo_config)
    end

    it 'validates the config and forwards id_tokens to the workload definition' do
      expect(Ci::Workloads::RunWorkloadService).to receive(:new).and_wrap_original do |method, **kwargs|
        expect(kwargs[:workload_definition].id_tokens).to eq('SIGSTORE_ID_TOKEN' => { 'aud' => 'sigstore' })
        method.call(**kwargs)
      end

      expect(execute).to be_success
    end
  end

  context 'when agent-config.yml declares malformed id_tokens' do
    using RSpec::Parameterized::TableSyntax

    let(:duo_config) { ::Gitlab::DuoAgentPlatform::Config.new(project) }
    let(:image) { nil }

    before do
      allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(true)
      allow(maintainer).to receive(:allowed_to_use?).and_return(true)
      project.project_setting.update!(duo_features_enabled: true, duo_remote_flows_enabled: true)
      # Stub blob_at before duo_config is built so Config eager-loads this YAML.
      allow(project.repository).to receive(:blob_at).and_call_original
      allow(project.repository).to receive(:blob_at)
        .with(project.default_branch, ::Gitlab::DuoAgentPlatform::Config::CONFIG_FILE_NAME, limit: anything)
        .and_return(fake_blob(path: ::Gitlab::DuoAgentPlatform::Config::CONFIG_FILE_NAME, data: agent_config_yaml))
      allow(::Gitlab::DuoAgentPlatform::Config).to receive(:new).with(project).and_return(duo_config)
    end

    # Unlike repository flow definitions (which RunService sanitizes defensively),
    # agent-config.yml is schema-validated here, so a malformed id_tokens block
    # must fail validation before the workload is ever built or run.
    where(:case_name, :agent_config_yaml) do
      'aud is missing'            | "id_tokens:\n  SIGSTORE_ID_TOKEN: {}\n"
      'aud is an empty string'    | "id_tokens:\n  SIGSTORE_ID_TOKEN:\n    aud: \"\"\n"
      'aud array entry is empty'  | "id_tokens:\n  SIGSTORE_ID_TOKEN:\n    aud:\n      - \"\"\n"
      'the token name is invalid' | "id_tokens:\n  \"1INVALID\":\n    aud: sigstore\n"
      'there are too many tokens' | (["id_tokens:"] + (1..21).map { |i| "  TOKEN_#{i}:\n    aud: sigstore" }).join("\n")
    end

    with_them do
      it 'returns an unprocessable_entity error and does not run the workload', :aggregate_failures do
        expect(Ci::Workloads::RunWorkloadService).not_to receive(:new)

        expect(execute).to be_error
        expect(execute.reason).to eq(:unprocessable_entity)
      end
    end
  end

  context 'with both setup_script and cache configuration' do
    let(:duo_config) { instance_double(::Gitlab::DuoAgentPlatform::Config) }
    let(:setup_commands) { ['npm ci', 'npm test'] }
    let(:cache_config) do
      {
        'key' => {
          'files' => ['package.json'],
          'prefix' => 'test'
        },
        'paths' => ['node_modules']
      }
    end

    before do
      allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(true)
      allow(maintainer).to receive(:allowed_to_use?).and_return(true)
      project.project_setting.update!(duo_features_enabled: true, duo_remote_flows_enabled: true)
      allow(::Gitlab::DuoAgentPlatform::Config).to receive(:new).with(project).and_return(duo_config)
      allow(duo_config).to receive_messages(
        config_present?: true,
        reference_repository_path: nil,
        default_image: 'node:18',
        id_tokens: nil,
        setup_script: setup_commands,
        cache_config: cache_config,
        network_policy: nil,
        valid_format?: true
      )
    end

    it 'includes both setup commands and cache configuration' do
      expect(Ci::Workloads::RunWorkloadService).to receive(:new) do |workload_definition:, **_kwargs|
        # Check setup commands are prepended
        commands = workload_definition.commands
        expect(commands[0]).to eq('npm ci')
        expect(commands[1]).to eq('npm test')
        expect(commands[2]).to eq('echo $DUO_WORKFLOW_DEFINITION')

        # Check cache is configured
        expect(workload_definition.cache).to eq(cache_config)

        # Check image is set
        expect(workload_definition.image).to eq('node:18')
      end.and_call_original

      expect(execute).to be_success
    end
  end

  context 'without agent configuration' do
    let(:duo_config) { instance_double(::Gitlab::DuoAgentPlatform::Config) }

    before do
      allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(true)
      allow(maintainer).to receive(:allowed_to_use?).and_return(true)
      project.project_setting.update!(duo_features_enabled: true, duo_remote_flows_enabled: true)
      allow(::Gitlab::DuoAgentPlatform::Config).to receive(:new).with(project).and_return(duo_config)
      allow(duo_config).to receive_messages(
        config_present?: false,
        reference_repository_path: nil,
        default_image: nil,
        id_tokens: nil,
        setup_script: nil,
        cache_config: nil,
        network_policy: nil,
        valid_format?: false
      )
    end

    it 'uses defaults and does not set cache or setup commands' do
      expect(Ci::Workloads::RunWorkloadService).to receive(:new) do |workload_definition:, **_kwargs|
        # Should use default or workflow image
        expect(workload_definition.image).to eq(image)

        # Should not have setup commands prepended
        commands = workload_definition.commands
        expect(commands.first).to eq('echo $DUO_WORKFLOW_DEFINITION')
        expect(commands.size).to eq(8)

        # Should not have cache
        expect(workload_definition.cache).to be_nil
      end.and_call_original

      expect(execute).to be_success
    end
  end

  context 'with priority ordering for all features' do
    let(:duo_config) { instance_double(::Gitlab::DuoAgentPlatform::Config) }
    let(:workflow_image) { 'workflow-priority:latest' }
    let(:config_image) { 'config-priority:latest' }

    before do
      allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(true)
      allow(maintainer).to receive(:allowed_to_use?).and_return(true)
      project.project_setting.update!(duo_features_enabled: true, duo_remote_flows_enabled: true)
      allow(::Gitlab::DuoAgentPlatform::Config).to receive(:new).with(project).and_return(duo_config)
    end

    context 'when workflow has image and config has all features' do
      let(:image) { workflow_image }

      before do
        allow(duo_config).to receive_messages(
          config_present?: true,
          reference_repository_path: nil,
          default_image: config_image,
          id_tokens: nil,
          setup_script: ['echo "from config"'],
          cache_config: { 'paths' => ['test'] },
          network_policy: {
            'allowed_domains' => ['*.gitlab.com'],
            'denied_domains' => ['example.gitlab.com']
          },
          valid_format?: true
        )
      end

      it 'uses workflow image but config setup_script and cache' do
        expect(Ci::Workloads::RunWorkloadService).to receive(:new) do |workload_definition:, **_kwargs|
          # Workflow image takes priority
          expect(workload_definition.image).to eq(workflow_image)

          # But setup_script from config is used
          expect(workload_definition.commands.first).to eq('echo "from config"')

          # And cache from config is used
          expect(workload_definition.cache).to eq({ 'paths' => ['test'] })
        end.and_call_original

        expect(execute).to be_success
      end
    end
  end

  describe 'LOG_LEVEL variable' do
    before do
      allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(true)
      project.project_setting.update!(duo_features_enabled: true, duo_remote_flows_enabled: true)
      allow(maintainer).to receive(:allowed_to_use?).and_return(true)
    end

    it 'sets LOG_LEVEL to debug' do
      allow(Ci::Workloads::RunWorkloadService).to receive(:new).and_call_original

      expect(execute).to be_success

      expect(Ci::Workloads::RunWorkloadService).to have_received(:new) do |workload_definition:, **_kwargs|
        expect(workload_definition.variables[:LOG_LEVEL]).to eq('debug')
      end
    end

    context 'when the flow keeps only metadata' do
      let(:workflow) do
        create(:duo_workflows_workflow, user: maintainer, image: image,
          workflow_definition: ::Ai::Catalog::FoundationalFlow::BL_SECURITY_FLOW_REFERENCE,
          **container_params)
      end

      it 'sets LOG_LEVEL to info' do
        allow(Ci::Workloads::RunWorkloadService).to receive(:new).and_call_original

        expect(execute).to be_success

        expect(Ci::Workloads::RunWorkloadService).to have_received(:new) do |workload_definition:, **_kwargs|
          expect(workload_definition.variables[:LOG_LEVEL]).to eq('info')
        end
      end
    end
  end

  describe 'GITLAB_DUO_SKILLS variable' do
    before do
      allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(true)
      project.project_setting.update!(duo_features_enabled: true, duo_remote_flows_enabled: true)
      allow(maintainer).to receive(:allowed_to_use?).and_return(true)
    end

    it "sets GITLAB_DUO_SKILLS to 'glab' to preload the skill in remote flows", :aggregate_failures do
      allow(Ci::Workloads::RunWorkloadService).to receive(:new).and_call_original

      expect(execute).to be_success

      expect(Ci::Workloads::RunWorkloadService).to have_received(:new) do |workload_definition:, **_kwargs|
        expect(workload_definition.variables[:GITLAB_DUO_SKILLS]).to eq('glab')
      end
    end
  end

  describe 'GLAB_CHECK_UPDATE variable' do
    before do
      allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(true)
      project.project_setting.update!(duo_features_enabled: true, duo_remote_flows_enabled: true)
      allow(maintainer).to receive(:allowed_to_use?).and_return(true)
    end

    it "sets GLAB_CHECK_UPDATE to '0' to suppress glab's update nudge", :aggregate_failures do
      allow(Ci::Workloads::RunWorkloadService).to receive(:new).and_call_original

      expect(execute).to be_success

      expect(Ci::Workloads::RunWorkloadService).to have_received(:new) do |workload_definition:, **_kwargs|
        expect(workload_definition.variables[:GLAB_CHECK_UPDATE]).to eq('0')
      end
    end
  end

  describe 'GLAB_IS_OAUTH2 variable' do
    before do
      allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(true)
      project.project_setting.update!(duo_features_enabled: true, duo_remote_flows_enabled: true)
      allow(maintainer).to receive(:allowed_to_use?).and_return(true)
    end

    it "sets GLAB_IS_OAUTH2 to 'true' so glab sends the token as Bearer", :aggregate_failures do
      allow(Ci::Workloads::RunWorkloadService).to receive(:new).and_call_original

      expect(execute).to be_success

      expect(Ci::Workloads::RunWorkloadService).to have_received(:new) do |workload_definition:, **_kwargs|
        expect(workload_definition.variables[:GLAB_IS_OAUTH2]).to eq('true')
        expect(workload_definition.variables[:GITLAB_TOKEN]).to eq('test-oauth-token')
      end
    end
  end

  describe 'DUO_WORKFLOW_SERVICE_TOKEN variable' do
    before do
      allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(true)
      project.project_setting.update!(duo_features_enabled: true, duo_remote_flows_enabled: true)
      allow(maintainer).to receive(:allowed_to_use?).and_return(true)
      allow(Ci::Workloads::RunWorkloadService).to receive(:new).and_call_original
    end

    it 'gives the job a placeholder instead of the minted token' do
      expect(execute).to be_success

      expect(Ci::Workloads::RunWorkloadService).to have_received(:new) do |workload_definition:, **_kwargs|
        expect(workload_definition.variables[:DUO_WORKFLOW_SERVICE_TOKEN])
          .to eq(described_class::DUO_WORKFLOW_SERVICE_TOKEN_PLACEHOLDER)
      end
    end
  end

  describe 'git environment variables' do
    let(:gitlab_uri) { URI.parse(Gitlab.config.gitlab.url) }

    # The host as git spells it in a credential request. URL-scoped credential.<scheme://host>
    # keys only match when a non-default port is included, so keep the two in step.
    let(:gitlab_credential_host) do
      if gitlab_uri.port == gitlab_uri.default_port
        gitlab_uri.host
      else
        "#{gitlab_uri.host}:#{gitlab_uri.port}"
      end
    end

    let(:credential_request) { "protocol=#{gitlab_uri.scheme}\nhost=#{gitlab_credential_host}\n" }

    before do
      allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(true)
      project.project_setting.update!(duo_features_enabled: true, duo_remote_flows_enabled: true)
      allow(maintainer).to receive(:allowed_to_use?).and_return(true)
      workflow.update!(user: maintainer)
    end

    it 'sets git security hardening variables' do
      expect(Ci::Workloads::RunWorkloadService)
        .to receive(:new).and_wrap_original do |method, **kwargs|
        variables = kwargs[:workload_definition].variables

        expect(variables[:GIT_TERMINAL_PROMPT]).to eq('0')
        expect(variables[:GIT_CONFIG_NOSYSTEM]).to eq('1')
        method.call(**kwargs)
      end

      expect(execute).to be_success
    end

    it 'sets GIT_PASSWORD to the OAuth token' do
      expect(Ci::Workloads::RunWorkloadService)
        .to receive(:new).and_wrap_original do |method, **kwargs|
        variables = kwargs[:workload_definition].variables

        expect(variables[:GIT_PASSWORD]).to eq('test-oauth-token')
        method.call(**kwargs)
      end

      expect(execute).to be_success
    end

    it 'sets git config variables for safe directory and URL rewriting' do
      expect(Ci::Workloads::RunWorkloadService)
        .to receive(:new).and_wrap_original do |method, **kwargs|
        variables = kwargs[:workload_definition].variables

        # key_0: safe.directory, key_1: url.insteadOf, key_2: reset of the helper list at the
        # GitLab scope, key_3: DAP OAuth credential.helper (URL-scoped), key_4: proactiveAuth
        expect(variables[:FF_GIT_URLS_WITHOUT_TOKENS]).to eq('true')
        expect(variables[:GIT_CONFIG_COUNT]).to eq('5')
        expect(variables[:GIT_CONFIG_KEY_0]).to eq('safe.directory')
        expect(variables[:GIT_CONFIG_VALUE_0]).to eq('/builds/*')
        expect(variables[:GIT_CONFIG_KEY_1]).to start_with('url.')
        expect(variables[:GIT_CONFIG_KEY_1]).to end_with('.insteadOf')
        expect(variables[:GIT_CONFIG_KEY_2]).to eq("credential.#{Gitlab.config.gitlab.url}.helper")
        expect(variables[:GIT_CONFIG_VALUE_2]).to eq('')
        expect(variables[:GIT_CONFIG_KEY_3]).to eq("credential.#{Gitlab.config.gitlab.url}.helper")
        expect(variables[:GIT_CONFIG_VALUE_3]).to eq(described_class.git_credential_helper)
        expect(variables[:GIT_CONFIG_KEY_4]).to eq("http.#{Gitlab.config.gitlab.url}.proactiveAuth")
        expect(variables[:GIT_CONFIG_VALUE_4]).to eq('basic')
        method.call(**kwargs)
      end

      expect(execute).to be_success
    end

    # The credential.<gitlab-url>.helper key is the real control, and these examples
    # deliberately bypass it: they install the helper unscoped, which is the shape the key
    # collapses to if the instance URL ever interpolates blank. What is under test is the
    # helper refusing on its own in that case.
    # Path-scoped credential keys match without useHttpPath, so using the full instance URL
    # (including any relative-URL path) narrows the scope to the GitLab instance path and
    # avoids offering the OAuth token to unrelated applications on the same host.
    context 'when the instance is installed under a relative URL root' do
      before do
        stub_config_setting(url: 'https://example.com/gitlab')
      end

      it 'scopes the credential key to the full instance URL, including the path' do
        expect(Ci::Workloads::RunWorkloadService)
          .to receive(:new).and_wrap_original do |method, **kwargs|
          keys = kwargs[:workload_definition].variables
            .select { |k, _| k.to_s.start_with?('GIT_CONFIG_KEY_') }.values

          expect(keys).to include('credential.https://example.com/gitlab.helper')
          expect(keys).not_to include('credential.https://example.com.helper')
          method.call(**kwargs)
        end

        expect(execute).to be_success
      end
    end

    describe "the helper's own guards" do
      let(:helper) { described_class.git_credential_helper }
      let(:other_protocol) { gitlab_uri.scheme == 'https' ? 'http' : 'https' }

      def fill(request, password: 'test-oauth-token')
        Open3.capture2e(
          {
            'GIT_CONFIG_COUNT' => '1',
            'GIT_CONFIG_KEY_0' => 'credential..helper',
            'GIT_CONFIG_VALUE_0' => helper,
            'GIT_PASSWORD' => password,
            'GIT_TERMINAL_PROMPT' => '0',
            'GIT_CONFIG_GLOBAL' => '/dev/null',
            'GIT_CONFIG_SYSTEM' => '/dev/null'
          },
          'git', 'credential', 'fill', stdin_data: request
        )
      end

      it 'serves the GitLab origin' do
        stdout, status = fill(credential_request)

        expect(status).to be_success, "git could not fill the credential: #{stdout}"
        expect(stdout).to include('username=oauth')
        expect(stdout).to include('password=test-oauth-token')
      end

      # A glob against the raw request would hand the token over here.
      it 'refuses a host that merely contains the GitLab host' do
        stdout, _status = fill("protocol=#{gitlab_uri.scheme}\nhost=#{gitlab_credential_host}.evil.test\n")

        expect(stdout).not_to include('username=oauth')
        expect(stdout).not_to include('test-oauth-token')
      end

      it 'refuses the right host on the wrong protocol' do
        stdout, _status = fill("protocol=#{other_protocol}\nhost=#{gitlab_credential_host}\n")

        expect(stdout).not_to include('username=oauth')
        expect(stdout).not_to include('test-oauth-token')
      end

      # Git accepts a bare `password=` as an empty password, so the helper has to decline
      # to answer rather than rely on its exit status.
      it 'answers nothing when the token is empty' do
        stdout, _status = fill(credential_request, password: '')

        expect(stdout).not_to include('username=oauth')
        expect(stdout).not_to include('password=')
      end
    end

    it 'wins over the Runner job-token helper that FF_GIT_URLS_WITHOUT_TOKENS installs' do
      expect(Ci::Workloads::RunWorkloadService)
        .to receive(:new).and_wrap_original do |method, **kwargs|
        variables = kwargs[:workload_definition].variables

        Dir.mktmpdir do |dir|
          # A representative Runner global config: its CI_JOB_TOKEN helper sits at the same
          # scope as ours, in a file GIT_CONFIG_GLOBAL include-chains, and config files are
          # read before GIT_CONFIG_* pairs - so it is tried first.
          ext_conf = File.join(dir, 'ext.conf')
          seed_conf = File.join(dir, 'seed.conf')
          scope = "credential.#{gitlab_uri.scheme}://#{gitlab_credential_host}"
          runner_helper = '!f(){ if [ "$1" = "get" ] ; then echo "password=${CI_JOB_TOKEN}" ; fi ; } ; f'

          [
            ['-f', ext_conf, '--replace-all', "#{scope}.helper", ''],
            ['-f', ext_conf, '--add', "#{scope}.helper", runner_helper],
            ['-f', ext_conf, "#{scope}.username", 'gitlab-ci-token'],
            ['-f', seed_conf, '--add', 'include.path', ext_conf]
          ].each do |args|
            out, status = Open3.capture2e('git', 'config', *args)
            raise "git config #{args.join(' ')} failed: #{out}" unless status.success?
          end

          git_env = variables.select { |k, _| k.to_s.start_with?('GIT_CONFIG_') }
            .transform_keys(&:to_s).transform_values(&:to_s)
            .merge(
              'GIT_CONFIG_GLOBAL' => seed_conf,
              'GIT_TERMINAL_PROMPT' => '0',
              'CI_JOB_TOKEN' => 'ci-job-token-must-not-win',
              'GIT_PASSWORD' => variables[:GIT_PASSWORD].to_s
            )

          stdout, status = Open3.capture2e(
            git_env, 'git', 'credential', 'fill', stdin_data: credential_request
          )

          expect(status).to be_success, "git could not fill the credential: #{stdout}"
          expect(stdout).to include('username=oauth')
          expect(stdout).to include("password=#{variables[:GIT_PASSWORD]}")
          expect(stdout).not_to include('ci-job-token-must-not-win')
        end

        method.call(**kwargs)
      end

      expect(execute).to be_success
    end

    it 'runs as the service account, authoring commits as itself and attributing them to the session user' do
      expect(Ci::Workloads::RunWorkloadService)
        .to receive(:new).and_wrap_original do |method, **kwargs|
        variables = kwargs[:workload_definition].variables

        expect(kwargs[:current_user]).to eq(service_account)
        expect(variables[:GIT_AUTHOR_NAME]).to eq(service_account.name)
        expect(variables[:GIT_AUTHOR_EMAIL]).to eq(service_account.commit_email_or_default)
        expect(variables[:GIT_COMMITTER_NAME]).to eq(maintainer.name)
        expect(variables[:GIT_COMMITTER_EMAIL]).to eq(maintainer.commit_email_or_default)
        method.call(**kwargs)
      end

      expect(execute).to be_success
    end

    # A variables-hash assertion cannot catch this class of bug: the defect was that no
    # rewrite ran at all, so whatever origin the runner left behind survived into the
    # flow. Run the real command against a repo whose origin carries a job token, as a
    # runner-side post_get_sources_script leaves it.
    it 'strips the job token a post_get_sources_script leaves in origin' do
      expect(Ci::Workloads::RunWorkloadService)
        .to receive(:new).and_wrap_original do |method, **kwargs|
        definition = kwargs[:workload_definition]

        Dir.mktmpdir do |dir|
          job_token_url =
            "#{Gitlab.config.gitlab.url.sub('://', '://gitlab-ci-token:JOB-TOKEN@')}/#{project.full_path}.git"

          [
            %w[init --quiet],
            ['remote', 'add', 'origin', job_token_url]
          ].each do |args|
            out, status = Open3.capture2e('git', '-C', dir, *args)
            raise "git #{args.join(' ')} failed: #{out}" unless status.success?
          end

          rewrite = definition.commands.grep(/remote set-url origin/).first
          expect(rewrite).to be_present, 'the job script does not rewrite origin'

          out, status = Open3.capture2e(
            {
              'CI_PROJECT_DIR' => dir,
              'DUO_WORKFLOW_GIT_HTTP_BASE_URL' => definition.variables[:DUO_WORKFLOW_GIT_HTTP_BASE_URL].to_s,
              'GITLAB_PROJECT_PATH' => definition.variables[:GITLAB_PROJECT_PATH].to_s
            },
            'sh', '-c', rewrite
          )
          raise "origin rewrite failed: #{out}" unless status.success?

          url, status = Open3.capture2e('git', '-C', dir, 'config', '--get', 'remote.origin.url')

          expect(status).to be_success, "could not read back origin: #{url}"
          expect(url.strip).to eq("#{Gitlab.config.gitlab.url.chomp('/')}/#{project.full_path}.git")
          expect(url).not_to include('JOB-TOKEN')
          expect(url).not_to include('gitlab-ci-token')
          expect(url).not_to include('@')
        end

        method.call(**kwargs)
      end

      expect(execute).to be_success
    end

    context 'when workload user has commit_email' do
      before do
        allow(maintainer).to receive_messages(
          commit_email: 'commit@example.com'
        )
      end

      it 'uses the commit_email for GIT_COMMITTER_EMAIL' do
        expect(Ci::Workloads::RunWorkloadService)
          .to receive(:new).and_wrap_original do |method, **kwargs|
          variables = kwargs[:workload_definition].variables

          expect(variables[:GIT_COMMITTER_EMAIL]).to eq('commit@example.com')
          method.call(**kwargs)
        end

        expect(execute).to be_success
      end
    end

    context 'when workload user has no commit_email' do
      before do
        allow(maintainer).to receive_messages(
          commit_email: nil,
          email: "email@example.com"
        )
      end

      it 'uses the email for GIT_COMMITTER_EMAIL' do
        expect(Ci::Workloads::RunWorkloadService)
          .to receive(:new).and_wrap_original do |method, **kwargs|
          variables = kwargs[:workload_definition].variables

          expect(variables[:GIT_COMMITTER_EMAIL]).to eq('email@example.com')
          method.call(**kwargs)
        end

        expect(execute).to be_success
      end
    end

    context 'when workload user does not respond to commit_email_or_default' do
      before do
        allow(maintainer).to receive(:respond_to?).and_call_original
        allow(maintainer).to receive(:respond_to?).with(:commit_email_or_default).and_return(false)
      end

      it 'sets GIT_COMMITTER_EMAIL to empty string' do
        expect(Ci::Workloads::RunWorkloadService)
          .to receive(:new).and_wrap_original do |method, **kwargs|
          variables = kwargs[:workload_definition].variables

          expect(variables[:GIT_COMMITTER_EMAIL]).to eq("")
          method.call(**kwargs)
        end

        expect(execute).to be_success
      end
    end

    context 'when workload user has name' do
      before do
        allow(maintainer).to receive_messages(name: 'Some User')
      end

      it 'uses that name for GIT_COMMITTER_NAME' do
        expect(Ci::Workloads::RunWorkloadService)
          .to receive(:new).and_wrap_original do |method, **kwargs|
          variables = kwargs[:workload_definition].variables

          expect(variables[:GIT_COMMITTER_NAME]).to eq('Some User')
          method.call(**kwargs)
        end

        expect(execute).to be_success
      end
    end

    context 'when workload user does not respond to name' do
      before do
        allow(maintainer).to receive(:respond_to?).and_call_original
        allow(maintainer).to receive(:respond_to?).with(:name).and_return(false)
      end

      it 'sets GIT_COMMITTER_NAME to empty string' do
        expect(Ci::Workloads::RunWorkloadService)
          .to receive(:new).and_wrap_original do |method, **kwargs|
          variables = kwargs[:workload_definition].variables

          expect(variables[:GIT_COMMITTER_NAME]).to eq("")
          method.call(**kwargs)
        end

        expect(execute).to be_success
      end
    end
  end

  context 'with full clone git variables', :aggregate_failures do
    include_context 'with Duo enabled'

    context 'with the developer flow' do
      let(:workflow) do
        create(:duo_workflows_workflow, user: maintainer, image: image,
          workflow_definition: 'developer/v1', **container_params)
      end

      it 'lets the runner do a full native clone and re-attaches HEAD to a named branch' do
        expect(Ci::Workloads::RunWorkloadService).to receive(:new).and_wrap_original do |method, **kwargs|
          definition = kwargs[:workload_definition]

          # The runner performs a full (GIT_DEPTH=0) native clone with its own git.
          # No GIT_STRATEGY=none, so there is no git-in-image requirement.
          expect(definition.variables[:GIT_STRATEGY]).to eq('clone')
          expect(definition.variables[:FF_USE_GIT_NATIVE_CLONE]).to eq('true')
          expect(definition.variables[:GIT_CLONE_EXTRA_FLAGS]).to eq('--quiet')
          expect(definition.variables).not_to have_key(:GIT_FETCH_EXTRA_FLAGS)
          expect(definition.variables[:GIT_DEPTH]).to eq(0)
          expect(definition.variables[:GIT_LFS_SKIP_SMUDGE]).to eq(1)

          # The runner clones a credential-free URL and both its clone and the agent's
          # later git ops authenticate through our credential.helper. proactiveAuth stays set.
          expect(definition.variables[:FF_GIT_URLS_WITHOUT_TOKENS]).to eq('true')
          expect(definition.variables.values).to include(described_class.git_credential_helper)
          expect(definition.variables.values).to include("http.#{Gitlab.config.gitlab.url}.proactiveAuth")

          script = definition.commands.join("\n")
          # Nothing is cloned in the job image anymore.
          expect(script).not_to include('command -v git >/dev/null 2>&1 ||')
          expect(script).not_to include('git clone --no-checkout')
          expect(script).not_to include('.dap-tmp')
          expect(script).not_to include('--filter=blob:none')
          # `git clone --revision` leaves no refspec; without this, `git fetch origin`
          # updates nothing and `git checkout <branch>` cannot resolve origin/<branch>.
          expect(script).to include('git config remote.origin.fetch "+refs/heads/*:refs/remotes/origin/*"')
          # Re-attach HEAD to a named branch, populate the base ref.
          expect(script).to include('git checkout -B "${DUO_WORKFLOW_SOURCE_BRANCH:-$CI_DEFAULT_BRANCH}"')
          expect(script).to include(
            'git fetch --no-tags origin ' \
              '"+refs/heads/${CI_DEFAULT_BRANCH}:refs/remotes/origin/${CI_DEFAULT_BRANCH}"'
          )
          # origin is rewritten, but to a credential-free URL: the helper supplies the
          # token on demand, keeping it out of .git/config and out of `ps`. The rewrite
          # is required rather than optional - a runner-side post_get_sources_script can
          # reset origin to CI_REPOSITORY_URL, which embeds CI_JOB_TOKEN and would take
          # precedence over the helper.
          expect(script).to include(
            'git -C "$CI_PROJECT_DIR" remote set-url origin ' \
              '"${DUO_WORKFLOW_GIT_HTTP_BASE_URL%/}/${GITLAB_PROJECT_PATH}.git"'
          )
          expect(script).not_to include('oauth:')
          expect(script).not_to include(params[:workflow_oauth_token])

          method.call(**kwargs)
        end

        expect(execute).to be_success
      end

      context 'without a source_branch' do
        before do
          params.delete(:source_branch)
        end

        it 'falls back to the default branch for DUO_WORKFLOW_SOURCE_BRANCH' do
          expect(Ci::Workloads::RunWorkloadService).to receive(:new).and_wrap_original do |method, **kwargs|
            definition = kwargs[:workload_definition]

            expect(definition.variables[:DUO_WORKFLOW_SOURCE_BRANCH]).to eq(project.default_branch_or_main)
            expect(definition.commands.join("\n"))
              .to include('git checkout -B "${DUO_WORKFLOW_SOURCE_BRANCH:-$CI_DEFAULT_BRANCH}"')

            method.call(**kwargs)
          end

          expect(execute).to be_success
        end
      end

      context 'when source_branch has been deleted (e.g. merged MR with deleted source branch)' do
        let(:params) { super().merge(source_branch: 'deleted-branch-after-merge') }

        it 'falls back to the default branch for DUO_WORKFLOW_SOURCE_BRANCH so git checkout does not fail' do
          expect(Ci::Workloads::RunWorkloadService).to receive(:new).and_wrap_original do |method, **kwargs|
            definition = kwargs[:workload_definition]

            expect(definition.variables[:DUO_WORKFLOW_SOURCE_BRANCH]).to eq(project.default_branch_or_main)
            expect(definition.commands.join("\n"))
              .to include('git checkout -B "${DUO_WORKFLOW_SOURCE_BRANCH:-$CI_DEFAULT_BRANCH}"')

            method.call(**kwargs)
          end

          expect(execute).to be_success
        end
      end
    end

    context 'with a non-developer flow' do
      it 'also gets the full native clone and HEAD re-attach' do
        expect(Ci::Workloads::RunWorkloadService).to receive(:new).and_wrap_original do |method, **kwargs|
          definition = kwargs[:workload_definition]

          expect(definition.variables[:GIT_STRATEGY]).to eq('clone')
          expect(definition.variables[:GIT_DEPTH]).to eq(0)
          expect(definition.variables).not_to have_key(:GIT_FETCH_EXTRA_FLAGS)
          script = definition.commands.join("\n")
          expect(script).not_to include('git clone')
          expect(script).to include('git checkout -B "${DUO_WORKFLOW_SOURCE_BRANCH:-$CI_DEFAULT_BRANCH}"')

          method.call(**kwargs)
        end

        expect(execute).to be_success
      end
    end
  end

  context 'with Git LFS skip configuration', :aggregate_failures do
    include_context 'with Duo enabled'

    it 'sets GIT_LFS_SKIP_SMUDGE to skip LFS smudging during clone' do
      expect(Ci::Workloads::RunWorkloadService).to receive(:new).and_wrap_original do |method, **kwargs|
        workload_definition = kwargs[:workload_definition]
        variables = workload_definition.variables

        expect(variables[:GIT_LFS_SKIP_SMUDGE]).to eq(1)

        method.call(**kwargs)
      end

      expect(execute).to be_success
    end
  end

  # Resolution itself is covered by ee/spec/models/ai/catalog/coding_environment_spec.rb.
  # These examples cover what the service does with the resolved value, and that both
  # declaration sources reach the resolver.
  context 'with coding_environment declaration', :aggregate_failures do
    include_context 'with Duo enabled'

    # Capture the definition handed to RunWorkloadService so that expectations live in
    # the example rather than inside the stub block, where a failure would abort the
    # call and cascade into a second, misleading one.
    let(:captured) { {} }

    before do
      allow(Ci::Workloads::RunWorkloadService).to receive(:new).and_wrap_original do |method, **kwargs|
        captured[:workload_definition] = kwargs[:workload_definition]
        method.call(**kwargs)
      end
    end

    # `execute` is a memoized subject, so repeated calls are free.
    def workload_definition
      expect(execute).to be_success

      captured.fetch(:workload_definition)
    end

    def variables
      workload_definition.variables
    end

    def script
      workload_definition.commands.join("\n")
    end

    shared_examples 'a workload with no coding environment' do
      it 'sets GIT_STRATEGY=none and omits every clone variable' do
        expect(variables[:GIT_STRATEGY]).to eq('none')
        expect(variables).not_to have_key(:GIT_DEPTH)
        expect(variables).not_to have_key(:GIT_FETCH_EXTRA_FLAGS)
        expect(variables).not_to have_key(:GIT_LFS_SKIP_SMUDGE)
        expect(variables).not_to have_key(:GET_SOURCES_ATTEMPTS)
      end

      it 'skips the coding environment commands' do
        expect(script).not_to include('git remote set-url origin')
        expect(script).not_to include('git checkout -B')
        expect(script).not_to include('git fetch --no-tags')
      end

      it 'skips local Orbit, which needs a checkout' do
        expect(script).not_to include('glab orbit')
      end
    end

    shared_examples 'a workload with a full coding environment' do
      it 'uses the native clone variables with source-stage retries' do
        expect(variables[:GIT_STRATEGY]).to eq('clone')
        expect(variables[:FF_USE_GIT_NATIVE_CLONE]).to eq('true')
        expect(variables[:GIT_DEPTH]).to eq(0)
        expect(variables).not_to have_key(:GIT_FETCH_EXTRA_FLAGS)
        expect(variables[:GIT_LFS_SKIP_SMUDGE]).to eq(1)
        expect(variables[:GET_SOURCES_ATTEMPTS]).to eq(6)
      end

      it 'runs the coding environment commands' do
        expect(script).to include('git config remote.origin.fetch "+refs/heads/*:refs/remotes/origin/*"')
        expect(script).to include('git checkout -B')
        expect(script).to include(
          'git -C "$CI_PROJECT_DIR" remote set-url origin ' \
            '"${DUO_WORKFLOW_GIT_HTTP_BASE_URL%/}/${GITLAB_PROJECT_PATH}.git"'
        )
      end

      it 'sets up local Orbit for the checkout' do
        expect(script).to include('glab orbit --yes setup duo --yes')
        expect(script).to include('glab orbit --yes workspace index --async .')
      end
    end

    context 'when a catalog flow declares none in flow_config' do
      let(:params) { super().merge(flow_config: { 'coding_environment' => 'none', 'version' => 'v1' }) }

      it_behaves_like 'a workload with no coding environment'

      it 'skips the cache configuration' do
        allow(Gitlab::DuoAgentPlatform::Config).to receive(:new).and_wrap_original do |method, *args|
          config = method.call(*args)
          allow(config).to receive(:cache_config).and_return({ 'key' => 'test-cache' })
          config
        end

        expect(workload_definition.cache).to be_nil
      end
    end

    context 'when a foundational flow declares none' do
      include_context 'with a foundational flow declaring coding_environment none'

      it_behaves_like 'a workload with no coding environment'
    end

    context 'with recommend_reviewers/v1 when the flag is enabled for the session user only' do
      let(:workflow) do
        create(:duo_workflows_workflow, user: maintainer, image: image, workflow_definition: 'recommend_reviewers/v1',
          merge_request: create(:merge_request, source_project: project), **container_params)
      end

      before do
        stub_feature_flags(recommend_reviewers_on_workhorse: maintainer)
      end

      it_behaves_like 'a workload with no coding environment'
    end

    context 'with a foundational chat agent' do
      let(:workflow) do
        create(:duo_workflows_workflow, user: maintainer, image: image,
          workflow_definition: workflow_definition, **container_params)
      end

      before do
        allow(Ability).to receive(:allowed?).and_call_original
        allow(Ability).to receive(:allowed?).with(maintainer, :execute_duo_workflow_in_ci, workflow).and_return(true)
      end

      context 'when the agent declares none' do
        let(:workflow_definition) { 'analytics_agent/v1' }

        it_behaves_like 'a workload with no coding environment'
      end

      context 'when the agent declares nothing' do
        let(:workflow_definition) { 'orbit_agent/v1' }

        it_behaves_like 'a workload with a full coding environment'
      end
    end

    context 'when a catalog flow declares full in flow_config' do
      let(:params) { super().merge(flow_config: { 'coding_environment' => 'full', 'version' => 'v1' }) }

      it_behaves_like 'a workload with a full coding environment'
    end

    context 'when nothing declares a coding environment' do
      it_behaves_like 'a workload with a full coding environment'
    end
  end

  describe 'session capsules' do
    include_context 'with Duo enabled'

    let(:captured) { {} }

    before do
      allow(Ci::Workloads::RunWorkloadService).to receive(:new).and_wrap_original do |method, **kwargs|
        captured[:workload_definition] = kwargs[:workload_definition]
        method.call(**kwargs)
      end
    end

    def workload_definition
      expect(execute).to be_success

      captured.fetch(:workload_definition)
    end

    it 'tells the CLI to capture the session through a variable kept inside the sandbox', :aggregate_failures do
      expect(workload_definition.variables[:DUO_WORKFLOW_CAPSULE_SESSION]).to eq('true')
      expect(workload_definition.commands.join("\n"))
        .to include('DUO_WORKFLOW_CAPSULE_SESSION="$DUO_WORKFLOW_CAPSULE_SESSION"')
      expect(workload_definition.commands.join("\n")).not_to include('--capsule-session')
    end

    context 'when the duo_workflow_session_capsules flag is disabled' do
      before do
        stub_feature_flags(duo_workflow_session_capsules: false)
      end

      it 'does not set the variable' do
        expect(workload_definition.variables).not_to have_key(:DUO_WORKFLOW_CAPSULE_SESSION)
      end
    end

    context 'when the session keeps metadata only' do
      before do
        allow(workflow).to receive(:metadata_content_retention?).and_return(true)
      end

      it 'does not set the variable' do
        expect(workload_definition.variables).not_to have_key(:DUO_WORKFLOW_CAPSULE_SESSION)
      end
    end

    context 'when the flow has no coding environment' do
      let(:params) { super().merge(flow_config: { 'coding_environment' => 'none', 'version' => 'v1' }) }

      it 'does not set the variable' do
        expect(workload_definition.variables).not_to have_key(:DUO_WORKFLOW_CAPSULE_SESSION)
      end
    end
  end

  context 'with a git_strategy reference repository in agent-config.yml', :aggregate_failures do
    include_context 'with Duo enabled'

    let(:duo_config) { ::Gitlab::DuoAgentPlatform::Config.new(project) }
    let(:captured) { [] }
    let(:agent_config_yaml) do
      <<~YAML
        setup_script:
          - bundle install
        git_strategy:
          reference_repository_path: /opt/duo/ref.git
      YAML
    end

    before do
      project.project_setting.update!(duo_features_enabled: true, duo_remote_flows_enabled: true)
      allow(project.repository).to receive(:blob_at).and_call_original
      allow(project.repository).to receive(:blob_at)
        .with(project.default_branch, ::Gitlab::DuoAgentPlatform::Config::CONFIG_FILE_NAME, limit: anything)
        .and_return(fake_blob(path: ::Gitlab::DuoAgentPlatform::Config::CONFIG_FILE_NAME, data: agent_config_yaml))
      allow(::Gitlab::DuoAgentPlatform::Config).to receive(:new).with(project).and_return(duo_config)
      allow(Ci::Workloads::RunWorkloadService).to receive(:new).and_wrap_original do |method, **kwargs|
        captured << kwargs[:workload_definition]
        method.call(**kwargs)
      end
    end

    def workload_definition
      expect(execute).to be_success

      captured.last
    end

    it 'replaces the runner clone with a job-script clone from the reference repository' do
      variables = workload_definition.variables

      expect(variables[:GIT_STRATEGY]).to eq('empty')
      expect(variables[:DUO_WORKFLOW_REFERENCE_REPOSITORY_PATH]).to eq('/opt/duo/ref.git')
      expect(variables).not_to have_key(:GIT_DEPTH)
      expect(variables).not_to have_key(:GET_SOURCES_ATTEMPTS)
    end

    it 'clones before setup_script and keeps the workspace fixup' do
      commands = workload_definition.commands
      clone_index = commands.index { |command| command.include?('.git/objects/info/alternates') }

      expect(clone_index).to be < commands.index('bundle install')
      expect(commands).to include('git checkout -B "${DUO_WORKFLOW_SOURCE_BRANCH:-$CI_DEFAULT_BRANCH}"')
    end
  end

  context 'when workflows_workload join table fails to create' do
    include_context 'with Duo enabled'

    it 'returns an error' do
      invalid_instance = ::Ai::DuoWorkflows::WorkflowsWorkload.new
      invalid_instance.valid?
      # Nasty hack since there is no easy way to stub workflow.workflows_workloads.create
      expect_next_instance_of(::Ai::DuoWorkflows::WorkflowsWorkload) do |instance|
        allow(instance).to receive_messages(
          persisted?: false,
          errors: invalid_instance.errors
        )
      end
      result = execute
      expect(result).to be_error
      expect(result.reason).to eq(:workflow_workload_failure)
    end
  end

  describe 'DUO_WORKFLOW_GOAL' do
    before do
      stub_licensed_features(ai_workflows: true)
      allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(true)
      allow(maintainer).to receive(:allowed_to_use?).and_return(true)
      project.project_setting.update!(duo_features_enabled: true, duo_remote_flows_enabled: true)
    end

    it 'sets DUO_WORKFLOW_GOAL to the goal param without modification' do
      expect(Ci::Workloads::RunWorkloadService)
        .to receive(:new).and_wrap_original do |method, **kwargs|
        variables = kwargs[:workload_definition].variables
        expect(variables[:DUO_WORKFLOW_GOAL]).to eq('test-goal')
        method.call(**kwargs)
      end

      expect(execute).to be_success
    end

    context 'when dap_session_tracking_enabled is true' do
      before do
        project.project_setting.update!(dap_session_tracking_enabled: true)
      end

      it 'still sets DUO_WORKFLOW_GOAL to the goal param without modification' do
        expect(Ci::Workloads::RunWorkloadService)
          .to receive(:new).and_wrap_original do |method, **kwargs|
          variables = kwargs[:workload_definition].variables
          expect(variables[:DUO_WORKFLOW_GOAL]).to eq('test-goal')
          method.call(**kwargs)
        end

        expect(execute).to be_success
      end
    end
  end

  describe 'git commit trailer hooks' do
    before do
      stub_licensed_features(ai_workflows: true)
      allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(true)
      allow(maintainer).to receive(:allowed_to_use?).and_return(true)
      project.project_setting.update!(duo_features_enabled: true, duo_remote_flows_enabled: true)
    end

    context 'when dap_session_tracking_enabled is true' do
      before do
        project.project_setting.update!(dap_session_tracking_enabled: true)
      end

      it 'installs a commit-msg hook in GIT_HOOKS_DIR', :aggregate_failures do
        expect(Ci::Workloads::RunWorkloadService)
          .to receive(:new).and_wrap_original do |method, **kwargs|
          commands = kwargs[:workload_definition].commands
          hooks_dir = described_class::GIT_HOOKS_DIR

          expect(commands).to include("mkdir -p #{hooks_dir}")
          expect(commands).to include(a_string_matching(/commit-msg/))
          expect(commands).to include("chmod +x #{hooks_dir}/commit-msg")
          method.call(**kwargs)
        end

        expect(execute).to be_success
      end

      it 'writes a hook that appends the Duo session trailers via git interpret-trailers', :aggregate_failures do
        expect(Ci::Workloads::RunWorkloadService)
          .to receive(:new).and_wrap_original do |method, **kwargs|
          commands = kwargs[:workload_definition].commands
          hook_write_cmd = commands.find { |c| c.include?('commit-msg') && c.include?('printf') }
          failure_msg = "expected a printf command writing commit-msg hook, got: #{commands.inspect}"
          expect(hook_write_cmd).to be_present, failure_msg

          # The trailer values are double-shell-escaped: once as --trailer args,
          # then again when the whole hook script is embedded in the printf command.
          expect(hook_write_cmd).to include('interpret-trailers')
          expect(hook_write_cmd).to include('addIfDifferent')
          double_escaped_coauthor = Shellwords.escape(Shellwords.escape('Co-authored-by: GitLab Duo <duo@gitlab.com>'))
          expect(hook_write_cmd).to include(double_escaped_coauthor)
          expect(hook_write_cmd).to include(workflow.web_url)
          method.call(**kwargs)
        end

        expect(execute).to be_success
      end

      it 'sets core.hooksPath via GIT_CONFIG to point to GIT_HOOKS_DIR', :aggregate_failures do
        expect(Ci::Workloads::RunWorkloadService)
          .to receive(:new).and_wrap_original do |method, **kwargs|
          variables = kwargs[:workload_definition].variables
          hooks_dir = described_class::GIT_HOOKS_DIR

          # key_0: safe.directory, key_1: url.insteadOf, key_2: core.hooksPath,
          # key_3: reset of the helper list at the GitLab scope,
          # key_4: DAP OAuth credential.helper (URL-scoped), key_5: proactiveAuth
          expect(variables[:GIT_CONFIG_COUNT]).to eq('6')
          expect(variables[:GIT_CONFIG_KEY_2]).to eq('core.hooksPath')
          expect(variables[:GIT_CONFIG_VALUE_2]).to eq(hooks_dir)
          expect(variables[:GIT_CONFIG_KEY_3]).to eq("credential.#{Gitlab.config.gitlab.url}.helper")
          expect(variables[:GIT_CONFIG_VALUE_3]).to eq('')
          expect(variables[:GIT_CONFIG_KEY_4]).to eq("credential.#{Gitlab.config.gitlab.url}.helper")
          expect(variables[:GIT_CONFIG_VALUE_4]).to eq(described_class.git_credential_helper)
          expect(variables[:GIT_CONFIG_KEY_5]).to eq("http.#{Gitlab.config.gitlab.url}.proactiveAuth")
          expect(variables[:GIT_CONFIG_VALUE_5]).to eq('basic')
          method.call(**kwargs)
        end

        expect(execute).to be_success
      end

      it 'places hook setup commands after sandbox setup and after setup_script commands', :aggregate_failures do
        expect(Ci::Workloads::RunWorkloadService)
          .to receive(:new).and_wrap_original do |method, **kwargs|
          commands = kwargs[:workload_definition].commands
          hooks_dir = described_class::GIT_HOOKS_DIR
          sandbox_cmd_idx = commands.index do |command|
            command.start_with?("mkdir -p -m 700 #{::Gitlab::DuoWorkflow::Sandbox::SANDBOX_SYSTEM_DIR}")
          end
          hook_mkdir_idx = commands.index("mkdir -p #{hooks_dir}")

          expect(sandbox_cmd_idx).not_to be_nil
          expect(hook_mkdir_idx).not_to be_nil
          expect(hook_mkdir_idx).to be > sandbox_cmd_idx
          method.call(**kwargs)
        end

        expect(execute).to be_success
      end

      context 'when a setup_script is configured' do
        let(:setup_script_cmd) { 'lefthook install' }
        let(:duo_config_double) { instance_double(::Gitlab::DuoAgentPlatform::Config) }

        before do
          allow(::Gitlab::DuoAgentPlatform::Config).to receive(:new).with(project).and_return(duo_config_double)
          allow(duo_config_double).to receive_messages(
            config_present?: true,
            reference_repository_path: nil,
            default_image: nil,
            setup_script: [setup_script_cmd],
            cache_config: nil,
            network_policy: nil,
            id_tokens: nil,
            valid_format?: true,
            validation_errors: []
          )
        end

        it 'places hook setup commands after setup_script commands', :aggregate_failures do
          expect(Ci::Workloads::RunWorkloadService)
            .to receive(:new).and_wrap_original do |method, **kwargs|
            commands = kwargs[:workload_definition].commands
            hooks_dir = described_class::GIT_HOOKS_DIR
            setup_script_idx = commands.index(setup_script_cmd)
            hook_mkdir_idx = commands.index("mkdir -p #{hooks_dir}")

            expect(setup_script_idx).not_to be_nil
            expect(hook_mkdir_idx).not_to be_nil
            expect(hook_mkdir_idx).to be > setup_script_idx,
              "expected hook setup (index #{hook_mkdir_idx}) to come after " \
                "setup_script (index #{setup_script_idx}) so that hook frameworks " \
                "like lefthook are detected and chained rather than overwritten"
            method.call(**kwargs)
          end

          expect(execute).to be_success
        end
      end

      it 'includes a command to preserve any pre-existing commit-msg hook as commit-msg.orig', :aggregate_failures do
        expect(Ci::Workloads::RunWorkloadService)
          .to receive(:new).and_wrap_original do |method, **kwargs|
          commands = kwargs[:workload_definition].commands
          hooks_dir = described_class::GIT_HOOKS_DIR
          preserve_cmd = commands.find { |c| c.include?('commit-msg.orig') && c.include?('mv') }

          expect(preserve_cmd).to be_present,
            "expected a command that renames an existing commit-msg to commit-msg.orig, got: #{commands.inspect}"
          expect(preserve_cmd).to include("#{hooks_dir}/commit-msg")
          expect(preserve_cmd).to include("#{hooks_dir}/commit-msg.orig")
          method.call(**kwargs)
        end

        expect(execute).to be_success
      end

      it 'writes a hook that executes commit-msg.orig before appending trailers', :aggregate_failures do
        expect(Ci::Workloads::RunWorkloadService)
          .to receive(:new).and_wrap_original do |method, **kwargs|
          commands = kwargs[:workload_definition].commands
          hooks_dir = described_class::GIT_HOOKS_DIR
          hook_write_cmd = commands.find { |c| c.include?('commit-msg') && c.include?('printf') }

          expect(hook_write_cmd).to be_present,
            "expected a printf command writing commit-msg hook, got: #{commands.inspect}"

          # The hook body is shell-escaped inside `printf %s <body> > file`. Reverse the
          # escaping so we can assert on the actual script the sandbox will execute.
          hook_body = Shellwords.split(hook_write_cmd)[2]

          # The hook must actually invoke the saved .orig hook (passing the message file
          # and propagating a rejection), not merely reference it in a comment.
          expect(hook_body).to include(%(if [ -x "#{hooks_dir}/commit-msg.orig" ]))
          expect(hook_body).to include(%("#{hooks_dir}/commit-msg.orig" "$1" || exit $?))
          # And it must run interpret-trailers, so both run on every commit.
          expect(hook_body).to include('git interpret-trailers')
          method.call(**kwargs)
        end

        expect(execute).to be_success
      end

      # A resumed workload reuses the filesystem, so the installer runs again over the
      # hook it wrote last time. Moving that hook to commit-msg.orig made it invoke
      # itself on every commit and discarded the framework hook the first run preserved.
      context 'when the hook is installed twice over the same hooks directory' do
        let(:hooks_dir) { Dir.mktmpdir }
        let(:hook_path) { File.join(hooks_dir, 'commit-msg') }
        let(:orig_hook_path) { File.join(hooks_dir, 'commit-msg.orig') }
        let(:framework_log) { File.join(hooks_dir, 'framework.log') }
        let(:framework_hook_body) { "#!/bin/sh\necho ran >> #{framework_log}\n" }

        before do
          stub_const("#{described_class}::GIT_HOOKS_DIR", hooks_dir)

          # A hook framework such as lefthook may have installed one during setup_script.
          File.write(hook_path, framework_hook_body)
          FileUtils.chmod(0o755, hook_path)
        end

        after do
          FileUtils.remove_entry(hooks_dir)
        end

        it 'keeps chaining the framework hook, which still accepts the commit and runs once' do
          install_commands = nil
          allow(Ci::Workloads::RunWorkloadService).to receive(:new).and_wrap_original do |method, **kwargs|
            install_commands = kwargs[:workload_definition].commands.grep(/#{Regexp.escape(hooks_dir)}/)
            method.call(**kwargs)
          end

          expect(execute).to be_success
          expect(install_commands).to be_present

          2.times do |run|
            output, status = Gitlab::Popen.popen(['sh', '-e', '-c', install_commands.join("\n")])
            expect(status).to eq(0), "hook installation run #{run + 1} failed: #{output}"
          end

          # Checked before the hook is invoked: a self-chained hook forks until the
          # machine gives up rather than failing an expectation.
          expect(File.read(orig_hook_path)).to eq(framework_hook_body),
            'expected commit-msg.orig to still be the framework hook, not our own wrapper'

          message_path = File.join(hooks_dir, 'COMMIT_EDITMSG')
          File.write(message_path, "Add a thing\n")
          output, status = Gitlab::Popen.popen([hook_path, message_path])

          expect(status).to eq(0), "commit-msg hook failed: #{output}"
          expect(File.read(framework_log).lines.size).to eq(1)
          expect(File.read(message_path)).to include("Duo-Session: #{workflow.web_url}")
        end
      end
    end

    context 'when dap_session_tracking_enabled is false' do
      before do
        project.project_setting.update!(dap_session_tracking_enabled: false)
      end

      it 'does not install a commit-msg hook', :aggregate_failures do
        expect(Ci::Workloads::RunWorkloadService)
          .to receive(:new).and_wrap_original do |method, **kwargs|
          commands = kwargs[:workload_definition].commands
          hooks_dir = described_class::GIT_HOOKS_DIR

          expect(commands).not_to include("mkdir -p #{hooks_dir}")
          expect(commands).not_to include("chmod +x #{hooks_dir}/commit-msg")
          method.call(**kwargs)
        end

        expect(execute).to be_success
      end

      it 'does not set core.hooksPath in GIT_CONFIG', :aggregate_failures do
        expect(Ci::Workloads::RunWorkloadService)
          .to receive(:new).and_wrap_original do |method, **kwargs|
          variables = kwargs[:workload_definition].variables

          # key_0: safe.directory, key_1: url.insteadOf, key_2: reset of the helper list at the
          # GitLab scope, key_3: DAP OAuth credential.helper (URL-scoped), key_4: proactiveAuth
          expect(variables[:GIT_CONFIG_COUNT]).to eq('5')
          git_config_keys = variables.select { |k, _| k.to_s.start_with?('GIT_CONFIG_KEY_') }.values
          expect(git_config_keys).not_to include('core.hooksPath')
          method.call(**kwargs)
        end

        expect(execute).to be_success
      end
    end

    context 'when coding_environment is none and dap_session_tracking_enabled is true' do
      include_context 'with a foundational flow declaring coding_environment none'

      before do
        project.project_setting.update!(dap_session_tracking_enabled: true)
      end

      it 'still installs the commit-msg hook even though there is no clone', :aggregate_failures do
        expect(Ci::Workloads::RunWorkloadService)
          .to receive(:new).and_wrap_original do |method, **kwargs|
          commands = kwargs[:workload_definition].commands
          hooks_dir = described_class::GIT_HOOKS_DIR

          expect(commands).to include("mkdir -p #{hooks_dir}")
          expect(commands).to include("chmod +x #{hooks_dir}/commit-msg")
          method.call(**kwargs)
        end

        expect(execute).to be_success
      end

      it 'still sets core.hooksPath via GIT_CONFIG so any git invocation picks up the hook', :aggregate_failures do
        expect(Ci::Workloads::RunWorkloadService)
          .to receive(:new).and_wrap_original do |method, **kwargs|
          variables = kwargs[:workload_definition].variables
          hooks_dir = described_class::GIT_HOOKS_DIR

          git_config_keys = variables.select { |k, _| k.to_s.start_with?('GIT_CONFIG_KEY_') }.values
          git_config_values = variables.select { |k, _| k.to_s.start_with?('GIT_CONFIG_VALUE_') }.values
          expect(git_config_keys).to include('core.hooksPath')
          expect(git_config_values).to include(hooks_dir)
          method.call(**kwargs)
        end

        expect(execute).to be_success
      end

      it 'does not run clone-related commands (no git remote set-url, no git checkout)', :aggregate_failures do
        expect(Ci::Workloads::RunWorkloadService)
          .to receive(:new).and_wrap_original do |method, **kwargs|
          commands = kwargs[:workload_definition].commands

          expect(commands.join("\n")).not_to include('git remote set-url origin')
          expect(commands.join("\n")).not_to include('git checkout -B')
          method.call(**kwargs)
        end

        expect(execute).to be_success
      end
    end
  end

  describe 'DUO_SESSION_TRACKING_ENABLED variable' do
    using RSpec::Parameterized::TableSyntax

    where(:setting_value, :expected_env_value) do
      true  | 'true'
      false | 'false'
    end

    with_them do
      before do
        stub_licensed_features(ai_workflows: true)

        allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(true)
        allow(maintainer).to receive(:allowed_to_use?).and_return(true)
        project.project_setting.update!(
          duo_features_enabled: true,
          duo_remote_flows_enabled: true,
          dap_session_tracking_enabled: setting_value
        )
      end

      it 'sets DUO_SESSION_TRACKING_ENABLED to the expected value' do
        expect(Ci::Workloads::RunWorkloadService)
          .to receive(:new).and_wrap_original do |method, **kwargs|
          variables = kwargs[:workload_definition].variables
          expect(variables[:DUO_SESSION_TRACKING_ENABLED]).to eq(expected_env_value)
          method.call(**kwargs)
        end

        expect(execute).to be_success
      end
    end
  end

  describe 'composite identity linking' do
    let(:service_account) { create(:user, :service_account, composite_identity_enforced: true) }

    before do
      project.add_member(service_account, Gitlab::Access::DEVELOPER)
      stub_licensed_features(ai_workflows: true)

      allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(true)
      allow(maintainer).to receive(:allowed_to_use?).and_return(true)
      project.project_setting.update!(duo_features_enabled: true, duo_remote_flows_enabled: true)
    end

    it 'links the service account for a permission check, not as the authenticated principal' do
      expect(execute).to be_success

      expect(::Gitlab::Auth::Identity.new(service_account).link_context).to eq(:permission_check)
      expect(::Gitlab::SafeRequestStore.store[::Gitlab::Auth::Identity::AUTHENTICATED_IDENTITY_KEY]).to be_nil
    end

    it 'leaves another service account free to link in the same request' do
      other_service_account = create(:user, :service_account, composite_identity_enforced: true)

      expect(execute).to be_success

      expect { ::Gitlab::Auth::Identity.new(other_service_account).link!(maintainer, context: :permission_check) }
        .not_to raise_error
    end
  end

  describe '#instance_image' do
    subject(:instance_image) { service.send(:instance_image) }

    let(:service) { described_class.new(workflow: workflow, params: params) }

    context 'when no setting is configured' do
      it 'returns the default image from registry.gitlab.com' do
        expect(instance_image).to eq(
          "registry.gitlab.com/#{described_class::IMAGE_PATH}"
        )
      end
    end

    context 'when duo_workflows_default_image_registry setting is configured' do
      before do
        stub_application_setting(duo_workflows_default_image_registry: 'instance-registry.example.com')
      end

      it 'uses the configured registry' do
        expect(instance_image).to eq(
          "instance-registry.example.com/#{described_class::IMAGE_PATH}"
        )
      end
    end

    context 'when registry includes port number' do
      before do
        stub_application_setting(duo_workflows_default_image_registry: 'registry.example.com:8080')
      end

      it 'preserves the port number in the image URL' do
        expect(instance_image).to eq(
          "registry.example.com:8080/#{described_class::IMAGE_PATH}"
        )
      end
    end

    context 'when registry is set to default value' do
      before do
        stub_application_setting(duo_workflows_default_image_registry: 'registry.gitlab.com')
      end

      it 'returns the default image from registry.gitlab.com' do
        expect(instance_image).to eq(
          "registry.gitlab.com/#{described_class::IMAGE_PATH}"
        )
      end
    end

    context 'when registry is set to empty string' do
      before do
        stub_application_setting(duo_workflows_default_image_registry: '')
      end

      it 'falls back to the default registry' do
        expect(instance_image).to eq("registry.gitlab.com/#{described_class::IMAGE_PATH}")
      end
    end

    context 'when registry already includes a path' do
      before do
        stub_application_setting(
          duo_workflows_default_image_registry: 'registry.example.com/my-org/my-image:v1.0'
        )
      end

      it 'uses the registry value as-is without appending IMAGE_PATH' do
        expect(instance_image).to eq('registry.example.com/my-org/my-image:v1.0')
      end
    end

    context 'when registry is a path prefix ending in a slash' do
      using RSpec::Parameterized::TableSyntax

      where(:registry) do
        [
          'harbor.example.com/proxygitlab/',
          'harbor.example.com/nested/proxy/',
          'harbor.example.com:5000/proxygitlab/'
        ]
      end

      with_them do
        before do
          stub_application_setting(duo_workflows_default_image_registry: registry)
        end

        it 'appends IMAGE_PATH to the prefix' do
          expect(instance_image).to eq("#{registry}#{described_class::IMAGE_PATH}")
        end
      end
    end

    context 'when registry is a full image reference' do
      using RSpec::Parameterized::TableSyntax

      digest = "sha256:#{'a1b2' * 16}"

      where(:registry) do
        [
          'registry.example.com/my-org/my-image',
          'registry.example.com/my-image',
          'harbor.example.com:5000/my-team/custom-image',
          'registry.example.com:5000/my-org/my-image:v1.0',
          "registry.example.com/my-image@#{digest}",
          "registry.example.com:5000/my-org/my-image@#{digest}"
        ]
      end

      with_them do
        before do
          stub_application_setting(duo_workflows_default_image_registry: registry)
        end

        it 'uses the registry value as-is without appending IMAGE_PATH' do
          expect(instance_image).to eq(registry)
        end
      end
    end

    context 'when registry is only a hostname (no path)' do
      before do
        stub_application_setting(duo_workflows_default_image_registry: 'registry.example.com')
      end

      it 'appends IMAGE_PATH to the hostname' do
        expect(instance_image).to eq("registry.example.com/#{described_class::IMAGE_PATH}")
      end
    end
  end
end
