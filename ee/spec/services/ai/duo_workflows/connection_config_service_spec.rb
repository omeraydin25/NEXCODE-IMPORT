# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::DuoWorkflows::ConnectionConfigService, feature_category: :duo_agent_platform do
  let_it_be(:organization) { create(:organization) }
  let_it_be(:user) { create(:user, organizations: [organization]) }
  let_it_be(:root_namespace) { create(:group) }
  let_it_be(:subgroup) { create(:group, parent: root_namespace) }
  let_it_be(:foreign_namespace) { create(:group) }
  let_it_be_with_reload(:project) { create(:project, group: subgroup) }
  let_it_be(:workflow) { create(:duo_workflows_workflow, user: user, project: project) }

  let(:gitlab_token) { 'gitlab-oauth-token' }
  let(:namespace) { root_namespace }
  let(:passed_project) { nil }
  let(:passed_billing_namespace) { root_namespace }
  let(:passed_workflow) { workflow }
  let(:forwarded_grpc_metadata) { {} }
  let(:client_type) { nil }
  let(:feature_setting) { nil }
  let(:should_bill) { false }
  let(:model_metadata_from_service) { {} }
  let(:cloud_connector_headers) do
    { 'authorization' => 'Bearer cc-token', 'x-gitlab-authentication-type' => 'oidc' }
  end

  # Captured so the tool access policies, which are only observable through the
  # cloud connector token claims, can be asserted on.
  let(:captured_cloud_connector_args) { {} }

  let(:mcp_config_service) do
    instance_double(
      Ai::DuoWorkflows::McpConfigService,
      execute: { gitlab: { URL: 'http://mcp.example.com' } },
      gitlab_enabled_tools: %w[get_issue list_issues],
      preapproved_tool_names: []
    )
  end

  let(:request_metadata) do
    described_class::RequestMetadata.new(
      project_id: '11',
      namespace_id: '22',
      client_type: client_type,
      organization_id: organization.id,
      feature_setting_name: :duo_agent_platform,
      user_selected_model_identifier: nil,
      user_selected_effort: nil,
      workflow_definition: 'chat',
      environment: nil,
      ai_catalog_item_version_id: nil,
      forwarded_grpc_metadata: forwarded_grpc_metadata,
      trusted_job_caller: false
    )
  end

  let(:service) do
    described_class.new(
      user,
      gitlab_token,
      root_namespace: root_namespace,
      billing_namespace: passed_billing_namespace,
      namespace: namespace,
      request_metadata: request_metadata,
      server_capabilities: ['some_capability'],
      workflow: passed_workflow,
      project: passed_project
    )
  end

  subject(:config) { service.execute }

  before do
    stub_feature_flags(duo_tool_governance_relaxed_defaults: false)
    allow(Gitlab::DuoWorkflow::Client).to receive(:cloud_connector_headers) do |**args|
      captured_cloud_connector_args.replace(args)
      cloud_connector_headers
    end
    allow(Gitlab::DuoWorkflow::Client).to receive_messages(
      url_for: 'dws.example.com:443',
      secure?: true,
      enable_extended_logging?: false
    )

    allow(Ai::FeatureSettingSelectionService).to receive(:new).and_return(
      instance_double(
        Ai::FeatureSettingSelectionService,
        execute: ServiceResponse.success(payload: feature_setting)
      )
    )
    allow(Ai::DuoWorkflows::McpConfigService).to receive(:new).and_return(mcp_config_service)
    allow(Ai::DuoWorkflows::DuoAgentPlatformModelMetadataService).to receive(:new).and_return(
      instance_double(
        Ai::DuoWorkflows::DuoAgentPlatformModelMetadataService,
        execute: model_metadata_from_service
      )
    )
    allow(Ai::SelfHostedDapBilling).to receive(:should_bill?).and_return(should_bill)
  end

  describe '#unavailable_message' do
    subject(:message) { service.unavailable_message }

    context 'with an offline cloud license' do
      before do
        license = build_stubbed(:license)
        allow(license).to receive(:offline_cloud_license?).and_return(true)
        allow(License).to receive(:current).and_return(license)
      end

      it 'names the feature that needs a self-hosted model' do
        expect(message).to include('"Agents & flows"')
      end

      context 'when the feature has a self-hosted model' do
        let(:feature_setting) { build_stubbed(:ai_feature_setting, :duo_agent_platform, provider: :self_hosted) }

        it { is_expected.to be_nil }
      end
    end

    context 'with an online license' do
      before do
        license = build_stubbed(:license)
        allow(license).to receive(:offline_cloud_license?).and_return(false)
        allow(License).to receive(:current).and_return(license)
      end

      it { is_expected.to be_nil }
    end

    context 'when the feature setting is disabled' do
      let(:feature_setting) { build_stubbed(:ai_feature_setting, :duo_agent_platform, provider: :disabled) }

      it 'says the feature is disabled on an online license', :aggregate_failures do
        license = build_stubbed(:license)
        allow(license).to receive(:offline_cloud_license?).and_return(false)
        allow(License).to receive(:current).and_return(license)

        expect(message).to include('feature is not turned on for the instance')
      end
    end
  end

  describe '#execute' do
    it 'returns the payload Workhorse expects' do
      expect(config).to include(
        Service: {
          Headers: a_hash_including('x-gitlab-unidirectional-streaming' => 'enabled'),
          URI: 'dws.example.com:443',
          Secure: true
        },
        GitlabToken: gitlab_token,
        McpServers: { gitlab: { URL: 'http://mcp.example.com' } },
        LockConcurrentFlow: true,
        ServerCapabilities: ['some_capability']
      )
    end

    it 'resolves the DWS endpoint from the feature setting' do
      config

      expect(Gitlab::DuoWorkflow::Client).to have_received(:url_for)
        .with(feature_setting: feature_setting, user: user)
      expect(Gitlab::DuoWorkflow::Client).to have_received(:secure?).with(feature_setting: feature_setting)
    end

    describe 'SkipInternalMcpHandshake' do
      it 'is true when the feature flag is enabled for the user' do
        stub_feature_flags(skip_dap_mcp_handshake_in_workhorse: user)

        expect(config[:SkipInternalMcpHandshake]).to be(true)
      end

      it 'is false when the feature flag is enabled only for another user' do
        stub_feature_flags(skip_dap_mcp_handshake_in_workhorse: create(:user))

        expect(config[:SkipInternalMcpHandshake]).to be(false)
      end
    end

    describe 'TimeoutHTTPRequests' do
      it 'follows the feature flag' do
        stub_feature_flags(timeout_dap_http_requests_in_workhorse: false)

        expect(config[:TimeoutHTTPRequests]).to be(false)
      end
    end

    describe 'MaxConcurrentActions' do
      it 'allows concurrent actions when the feature flag is enabled' do
        stub_feature_flags(duo_workflow_concurrent_actions_in_workhorse: user)

        expect(config[:MaxConcurrentActions]).to eq(described_class::MAX_CONCURRENT_ACTIONS)
      end

      it 'runs actions one at a time when the feature flag is disabled' do
        stub_feature_flags(duo_workflow_concurrent_actions_in_workhorse: false)

        expect(config[:MaxConcurrentActions]).to eq(1)
      end
    end
  end

  describe 'gRPC headers' do
    subject(:grpc_headers) { config.dig(:Service, :Headers) }

    it 'builds on the cloud connector headers' do
      expect(grpc_headers).to include(
        'authorization' => 'Bearer cc-token',
        'x-gitlab-authentication-type' => 'oidc',
        'x-gitlab-unidirectional-streaming' => 'enabled',
        'x-gitlab-enabled-mcp-server-tools' => 'get_issue,list_issues',
        'x-gitlab-self-hosted-dap-billing-enabled' => 'false',
        'x-gitlab-extended-logging' => 'false'
      )
    end

    it 'does not send the GitLab token to DWS' do
      expect(grpc_headers).not_to have_key('x-gitlab-oauth-token')
    end

    it 'still returns the GitLab token to Workhorse' do
      expect(config[:GitlabToken]).to eq(gitlab_token)
    end

    it 'adds the organization header' do
      expect(grpc_headers).to include('x-gitlab-organization-id' => organization.id.to_s)
    end

    it 'passes the request identity to the cloud connector headers' do
      grpc_headers

      expect(Gitlab::DuoWorkflow::Client).to have_received(:cloud_connector_headers)
        .with(hash_including(
          user: user,
          project_id: '11',
          namespace_id: 22,
          governing_namespace_id: root_namespace.id
        ))
    end

    context 'when the workflow has a service account' do
      let_it_be(:service_account) { create(:user, :service_account) }

      let(:passed_workflow) do
        create(:duo_workflows_workflow, user: user, project: project, service_account: service_account,
          billing_subject: billing_subject)
      end

      context 'when billed to the person' do
        let(:billing_subject) { :person }

        it 'attributes usage to the workflow user' do
          grpc_headers

          expect(Gitlab::DuoWorkflow::Client).to have_received(:cloud_connector_headers)
            .with(hash_including(subject: user))
        end
      end

      context 'when billed to the service account' do
        let(:billing_subject) { :service_account }

        it 'attributes usage to the service account' do
          grpc_headers

          expect(Gitlab::DuoWorkflow::Client).to have_received(:cloud_connector_headers)
            .with(hash_including(subject: service_account))
        end
      end
    end

    context 'when there is no workflow' do
      let(:passed_workflow) { nil }

      it 'attributes usage to the current user' do
        grpc_headers

        expect(Gitlab::DuoWorkflow::Client).to have_received(:cloud_connector_headers)
          .with(hash_including(subject: user))
      end
    end

    context 'when the billing namespace differs from the requested namespace', :saas_gitlab_com_subscriptions do
      using RSpec::Parameterized::TableSyntax

      let_it_be(:billing_namespace) { create(:group) }

      let(:passed_billing_namespace) { billing_namespace }
      let(:pilot_namespace) { false }

      before do
        stub_feature_flags(internal_ai_usage: pilot_namespace)
        allow(Gitlab::DuoWorkflow::Client).to receive(:cloud_connector_headers).and_call_original
        allow(::CloudConnector::Tokens).to receive(:get).and_return('token')
        allow_next_instance_of(::Gitlab::Tracking::StandardContext) do |context|
          allow(context).to receive(:gitlab_team_member?).and_return(true)
        end
      end

      where(:pilot_namespace, :skip_usage_cutoff, :expected_flags) do
        ref(:billing_namespace) | false | ['internal_ai_usage']
        ref(:root_namespace)    | true  | []
      end

      with_them do
        it 'uses the billing namespace for headers and token claims', :aggregate_failures do
          expect(::CloudConnector::Tokens).to receive(:get).with(
            hash_including(extra_claims: hash_including(
              gitlab_team_member: true,
              skip_usage_cutoff: skip_usage_cutoff,
              gitlab_root_namespace_id: billing_namespace.id
            ))
          ).and_return('token')

          expect(grpc_headers['x-gitlab-root-namespace-id']).to eq(billing_namespace.id.to_s)
          expect(grpc_headers['x-gitlab-enabled-feature-flags'].split(',')).to match_array(expected_flags)
        end
      end

      context 'when the requested namespace is a trial without credits' do
        before do
          create(:gitlab_subscription, :active_trial, :ultimate_trial, namespace: root_namespace)
        end

        it 'allows paid credit models using the billing namespace entitlement' do
          expect(::CloudConnector::Tokens).to receive(:get).with(
            hash_including(extra_claims: hash_including(gitlab_paid_credit_models_allowed: true))
          ).and_return('token')

          grpc_headers
        end
      end
    end

    describe 'trusted flow claims', :saas_gitlab_com_subscriptions do
      let(:request_metadata) { super().with(trusted_job_caller: true) }
      let(:flow_claim_keys) { %i[flow_config_id flow_version flow_config_schema_version restricted_flow_config_id] }
      let(:sent_flow_claims) { captured_cloud_connector_args.slice(*flow_claim_keys).compact }

      def run_metadata(flow_id:, schema_version:, flow_version:, run_flow_version: flow_version)
        {
          flow_id: flow_id, schema_version: schema_version, flow_version: flow_version,
          flow_version_constraint: run_flow_version, run_flow_version: run_flow_version
        }.compact.to_json
      end

      context 'when the workflow\'s own job started a recorded flow' do
        let(:passed_workflow) do
          create(:duo_workflows_workflow, user: user, project: project, workflow_definition: 'developer/v1',
            flow_metadata_json: run_metadata(flow_id: 'developer', schema_version: 'v1', flow_version: '3.1.0',
              run_flow_version: '^3.0.0'))
        end

        it 'binds the token to the flow and version the job started with, without re-resolving it' do
          expect(::Ai::DuoWorkflows::FoundationalFlowStartParamsResolver).not_to receive(:call)

          grpc_headers

          expect(sent_flow_claims).to eq(
            flow_config_id: 'developer', flow_config_schema_version: 'v1', flow_version: '^3.0.0'
          )
        end

        context 'when the caller is not the workflow\'s own job' do
          let(:request_metadata) { super().with(trusted_job_caller: false) }

          it 'sends none' do
            grpc_headers

            expect(sent_flow_claims).to be_empty
          end
        end
      end

      context 'when the session has no run version recorded' do
        let(:passed_workflow) do
          create(:duo_workflows_workflow, user: user, project: project, workflow_definition: 'developer/v1',
            flow_metadata_json: ::Ai::DuoWorkflows::FlowMetadata.started(
              flow_config_id: 'developer', flow_config_schema_version: 'v1', flow_version: '^3.0.0'
            ))
        end

        it 'sends none' do
          grpc_headers

          expect(sent_flow_claims).to be_empty
        end
      end

      context 'when the flow was only reported by the client' do
        let(:passed_workflow) do
          create(:duo_workflows_workflow, user: user, project: project, workflow_definition: 'bl_security/experimental',
            flow_metadata_json: { flow_id: 'bl_security', schema_version: 'experimental', flow_version: '1.0.0',
                                  run_flow_version: '1.0.0' }.to_json)
        end

        it 'sends none and does not resolve one' do
          expect(::Ai::DuoWorkflows::FoundationalFlowStartParamsResolver).not_to receive(:call)

          grpc_headers

          expect(sent_flow_claims).to be_empty
        end
      end

      # The client picks its own flow version on every start, so Rails has nothing trusted to bind.
      context 'when the session is a Duo CLI session run by the client' do
        let(:passed_workflow) do
          create(:duo_workflows_workflow, :duo_cli, user: user, project: project, execution_mode: :client)
        end

        it 'sends none and does not resolve one' do
          expect(::Ai::DuoWorkflows::FoundationalFlowStartParamsResolver).not_to receive(:call)

          grpc_headers

          expect(sent_flow_claims).to be_empty
        end
      end

      context 'when the workflow runs a gitlab_hosted_runner_only flow' do
        let(:passed_workflow) do
          create(:duo_workflows_workflow, user: user, project: project, workflow_definition: 'bl_security/experimental',
            flow_metadata_json: run_metadata(flow_id: 'bl_security', schema_version: 'experimental',
              flow_version: '1.0.0'))
        end

        it 'also names the flow for the restricted-flow proof' do
          grpc_headers

          expect(sent_flow_claims).to eq(
            flow_config_id: 'bl_security', flow_config_schema_version: 'experimental', flow_version: '1.0.0',
            restricted_flow_config_id: 'bl_security'
          )
        end

        context 'when the flow is blocked by its feature flag' do
          before do
            stub_feature_flags(bl_security_analyzer: false)
          end

          it 'sends none' do
            grpc_headers

            expect(sent_flow_claims).to be_empty
          end
        end

        context 'on Self-Managed, where the flow runs on the instance\'s own runners' do
          include_context 'with bl_security enabled for the instance'

          before do
            stub_saas_features(gitlab_com_subscriptions: false)
          end

          it 'sends the flow claims but names no flow for the restricted-flow proof' do
            grpc_headers

            expect(sent_flow_claims).to eq(
              flow_config_id: 'bl_security', flow_config_schema_version: 'experimental', flow_version: '1.0.0'
            )
          end
        end
      end

      context 'when the workflow is not a foundational flow' do
        let(:passed_workflow) do
          create(:duo_workflows_workflow, user: user, project: project, workflow_definition: 'custom_flow/v1')
        end

        it 'sends none and does not resolve one' do
          expect(::Ai::DuoWorkflows::FoundationalFlowStartParamsResolver).not_to receive(:call)

          grpc_headers

          expect(sent_flow_claims).to be_empty
        end
      end

      context 'when there is no workflow' do
        let(:passed_workflow) { nil }
        let(:request_metadata) { super().with(trusted_job_caller: false) }

        it 'sends none' do
          grpc_headers

          expect(sent_flow_claims).to be_empty
        end
      end
    end

    describe 'fetched flow digest claim' do
      let_it_be(:flow) { create(:ai_catalog_flow, project: project) }
      let_it_be(:flow_workflow) do
        create(:duo_workflows_workflow, user: user, project: project,
          workflow_definition: ::Ai::DuoWorkflows::Workflow::AI_CATALOG_AGENT_FLOW_TYPE,
          ai_catalog_item_version: flow.latest_version)
      end

      let(:passed_workflow) { flow_workflow }
      let(:request_metadata) { super().with(trusted_job_caller: true) }
      let(:dws_client) do
        token = JWT.encode({ 'flow_config_digest' => 'abc123' }, nil, 'none')

        instance_double(Ai::DuoWorkflow::DuoWorkflowService::Client,
          generate_token: ServiceResponse.success(payload: { token: token }))
      end

      before do
        allow(Ai::DuoWorkflow::DuoWorkflowService::Client).to receive(:new).and_return(dws_client)
        allow(Gitlab::DuoWorkflow::Client).to receive(:self_managed_service?).and_return(false)
      end

      it 'copies the digest DWS puts in a token for the flow config', :aggregate_failures do
        grpc_headers

        expect(dws_client).to have_received(:generate_token).with(flow_config: flow.latest_version.flow_config)
        expect(captured_cloud_connector_args[:flow_config_digest]).to eq('abc123')
      end

      context 'when DWS cannot mint the token' do
        let(:dws_client) do
          instance_double(Ai::DuoWorkflow::DuoWorkflowService::Client,
            generate_token: ServiceResponse.error(message: 'unavailable'))
        end

        it 'is not sent and logs why', :aggregate_failures do
          expect(Gitlab::AppLogger).to receive(:warn).with(
            Labkit::Fields::LOG_MESSAGE => 'Fetched flow config digest is not available',
            Labkit::Fields::DUO_WORKFLOW_ID => flow_workflow.id,
            Labkit::Fields::ERROR_MESSAGE => 'unavailable'
          )

          grpc_headers

          expect(captured_cloud_connector_args[:flow_config_digest]).to be_nil
        end
      end

      context 'when DWS returns a token with no digest claim' do
        let(:dws_client) do
          token = JWT.encode({ 'sub' => 'workflow' }, nil, 'none')

          instance_double(Ai::DuoWorkflow::DuoWorkflowService::Client,
            generate_token: ServiceResponse.success(payload: { token: token }))
        end

        it 'is not sent and logs why', :aggregate_failures do
          expect(Gitlab::AppLogger).to receive(:warn).with(
            Labkit::Fields::LOG_MESSAGE => 'Fetched flow config digest is not available',
            Labkit::Fields::DUO_WORKFLOW_ID => flow_workflow.id,
            Labkit::Fields::ERROR_MESSAGE => 'The token has no flow_config_digest claim'
          )

          grpc_headers

          expect(captured_cloud_connector_args[:flow_config_digest]).to be_nil
        end
      end

      context 'when DWS returns a token that cannot be decoded' do
        let(:dws_client) do
          instance_double(Ai::DuoWorkflow::DuoWorkflowService::Client,
            generate_token: ServiceResponse.success(payload: { token: 'not-a-jwt' }))
        end

        it 'is not sent and logs why', :aggregate_failures do
          expect(Gitlab::AppLogger).to receive(:warn).with(
            hash_including(
              Labkit::Fields::LOG_MESSAGE => 'Fetched flow config digest is not available',
              Labkit::Fields::DUO_WORKFLOW_ID => flow_workflow.id
            )
          )

          grpc_headers

          expect(captured_cloud_connector_args[:flow_config_digest]).to be_nil
        end
      end

      context 'when the instance runs DWS' do
        def dws_client_with(capabilities)
          token = JWT.encode({ 'flow_config_digest' => 'abc123' }, nil, 'none')

          instance_double(Ai::DuoWorkflow::DuoWorkflowService::Client,
            generate_token: ServiceResponse.success(payload: { token: token, capabilities: capabilities }))
        end

        before do
          allow(Gitlab::DuoWorkflow::Client).to receive(:self_managed_service?).and_return(true)
        end

        context 'when DWS does not send the fetch_flow_config capability' do
          let(:dws_client) { dws_client_with(%w[inline_flow_config_binding]) }

          it 'is not sent, because the job sends the flow inline' do
            grpc_headers

            expect(captured_cloud_connector_args[:flow_config_digest]).to be_nil
          end
        end

        context 'when DWS sends the fetch_flow_config capability' do
          let(:dws_client) { dws_client_with(%w[inline_flow_config_binding fetch_flow_config]) }

          it 'is sent' do
            grpc_headers

            expect(captured_cloud_connector_args[:flow_config_digest]).to eq('abc123')
          end
        end
      end

      context 'when the caller is not the workflow\'s own job' do
        let(:request_metadata) { super().with(trusted_job_caller: false) }

        it 'is not sent and DWS is not asked' do
          grpc_headers

          expect(captured_cloud_connector_args[:flow_config_digest]).to be_nil
          expect(Ai::DuoWorkflow::DuoWorkflowService::Client).not_to have_received(:new)
        end
      end

      context 'when ai_catalog_fetch_flow_config is disabled' do
        before do
          stub_feature_flags(ai_catalog_fetch_flow_config: false)
        end

        it 'is not sent and DWS is not asked' do
          grpc_headers

          expect(captured_cloud_connector_args[:flow_config_digest]).to be_nil
          expect(Ai::DuoWorkflow::DuoWorkflowService::Client).not_to have_received(:new)
        end
      end

      context 'when there is no workflow' do
        let(:passed_workflow) { nil }
        let(:request_metadata) { super().with(trusted_job_caller: false) }

        it 'is not sent' do
          grpc_headers

          expect(captured_cloud_connector_args[:flow_config_digest]).to be_nil
        end
      end
    end

    describe 'client type' do
      context 'when sent as a param' do
        let(:client_type) { 'browser' }

        it 'is used' do
          expect(grpc_headers).to include('x-gitlab-client-type' => 'browser')
        end
      end

      context 'when sent as both a param and a header' do
        let(:client_type) { 'browser' }
        let(:forwarded_grpc_metadata) { { 'x-gitlab-client-type' => 'vscode' } }

        it 'prefers the forwarded header' do
          expect(grpc_headers).to include('x-gitlab-client-type' => 'vscode')
        end
      end

      context 'when neither is sent' do
        it 'falls back to the identity resolved for the request' do
          Gitlab::ApplicationContext.with_context(client_type: 'mobile', client_name: 'gitlab-mobile-ios') do
            expect(grpc_headers).to include(
              'x-gitlab-client-type' => 'mobile',
              'x-gitlab-client-name' => 'gitlab-mobile-ios'
            )
          end
        end
      end
    end

    describe 'forwarded metadata' do
      let(:forwarded_grpc_metadata) { { 'x-gitlab-client-name' => 'gitlab-vscode-extension' } }

      it 'is merged in' do
        expect(grpc_headers).to include('x-gitlab-client-name' => 'gitlab-vscode-extension')
      end
    end

    describe 'model prompt cache' do
      it 'reads the namespace setting' do
        allow(namespace).to receive(:namespace_settings).and_return(
          instance_double(NamespaceSetting, model_prompt_cache_enabled: true)
        )

        expect(grpc_headers).to include('x-gitlab-model-prompt-cache-enabled' => 'true')
      end

      context 'when the namespace has no settings' do
        it 'falls back to the root namespace' do
          allow(namespace).to receive(:namespace_settings).and_return(nil)
          allow(root_namespace).to receive(:model_prompt_cache_enabled).and_return(true)

          expect(grpc_headers).to include('x-gitlab-model-prompt-cache-enabled' => 'true')
        end
      end
    end

    describe 'model metadata' do
      let(:model_metadata_from_service) { { 'x-gitlab-model-metadata' => 'from-service' } }

      it 'uses the resolved model metadata' do
        expect(grpc_headers).to include('x-gitlab-model-metadata' => 'from-service')
      end

      context 'when the user selected an effort level' do
        let(:request_metadata) { super().with(user_selected_effort: 'high') }

        it 'resolves the metadata with the level' do
          grpc_headers

          expect(Ai::DuoWorkflows::DuoAgentPlatformModelMetadataService).to have_received(:new)
            .with(hash_including(user_selected_effort: 'high'))
        end
      end

      context 'when the workflow stored the model it resolved to' do
        let(:stored_metadata) { '{"provider":"gitlab","name":"claude_sonnet_4_5_vertex"}' }
        let(:parser) do
          instance_double(
            Gitlab::Ai::ModelSelection::ModelDefinitionResponseParser,
            default_model_refs_for_feature: %w[claude_sonnet_4_5 claude_sonnet_4_5_vertex]
          )
        end

        before do
          allow(workflow).to receive(:model_metadata_json).and_return(stored_metadata)
          allow(Ai::ModelSelection::ModelDefinitions).to receive(:fetch).and_return(
            instance_double(Ai::ModelSelection::ModelDefinitions, parser: parser)
          )
        end

        it 'replays the stored metadata instead of re-resolving' do
          expect(grpc_headers).to include(
            Gitlab::Llm::AiGateway::AgentPlatform::ModelMetadata::HEADER_KEY => stored_metadata
          )
          expect(Ai::DuoWorkflows::DuoAgentPlatformModelMetadataService).not_to have_received(:new)
        end

        context 'when the stored metadata carries an effort level' do
          let(:stored_metadata) { '{"provider":"gitlab","name":"claude_sonnet_4_5_vertex","effort":"low"}' }

          def replayed_metadata
            Gitlab::Json::SafeParser.parse(grpc_headers[Gitlab::Llm::AiGateway::AgentPlatform::ModelMetadata::HEADER_KEY])
          end

          it 'drops the stored level, since the level belongs to the request' do
            expect(replayed_metadata).to eq('provider' => 'gitlab', 'name' => 'claude_sonnet_4_5_vertex')
          end

          context 'when the user selected an effort level' do
            let(:request_metadata) { super().with(user_selected_effort: 'high') }

            it 'replays the stored model with the level from the request' do
              expect(replayed_metadata).to eq(
                'provider' => 'gitlab', 'name' => 'claude_sonnet_4_5_vertex', 'effort' => 'high'
              )
              expect(Ai::DuoWorkflows::DuoAgentPlatformModelMetadataService).not_to have_received(:new)
            end
          end
        end

        context 'when the user selected a model' do
          let(:request_metadata) { super().with(user_selected_model_identifier: 'fable_5_1') }

          it 're-resolves from the user selection' do
            expect(grpc_headers).to include('x-gitlab-model-metadata' => 'from-service')
            expect(grpc_headers)
              .not_to include(Gitlab::Llm::AiGateway::AgentPlatform::ModelMetadata::HEADER_KEY)

            expect(Ai::DuoWorkflows::DuoAgentPlatformModelMetadataService).to have_received(:new)
              .with(hash_including(user_selected_model_identifier: 'fable_5_1'))
          end
        end

        context 'when the stored model is no longer one the default balances across' do
          let(:stored_metadata) { '{"provider":"gitlab","name":"fable_5_1"}' }

          it 're-resolves so switching back to the default takes effect' do
            expect(grpc_headers).to include('x-gitlab-model-metadata' => 'from-service')
            expect(grpc_headers)
              .not_to include(Gitlab::Llm::AiGateway::AgentPlatform::ModelMetadata::HEADER_KEY)
          end
        end

        context 'when the stored metadata does not name a model' do
          let(:stored_metadata) { '{"provider":"gitlab"}' }

          it 're-resolves' do
            expect(grpc_headers).to include('x-gitlab-model-metadata' => 'from-service')
          end
        end

        context 'when the stored metadata is malformed' do
          let(:stored_metadata) { 'not json' }

          it 're-resolves' do
            expect(grpc_headers).to include('x-gitlab-model-metadata' => 'from-service')
          end
        end

        context 'when the stored metadata is not a JSON object' do
          let(:stored_metadata) { '["claude_sonnet_4_5_vertex"]' }

          it 're-resolves' do
            expect(grpc_headers).to include('x-gitlab-model-metadata' => 'from-service')
          end
        end

        context 'when the model definitions are unavailable' do
          let(:parser) { nil }

          it 're-resolves' do
            expect(grpc_headers).to include('x-gitlab-model-metadata' => 'from-service')
          end
        end
      end
    end
  end

  describe 'CloudServiceForSelfHosted' do
    it 'is absent when the instance is not billed for self-hosted DAP' do
      expect(config[:CloudServiceForSelfHosted]).to be_nil
    end

    context 'when the instance is billed for self-hosted DAP' do
      let(:should_bill) { true }

      before do
        allow(CloudConnector::Tokens).to receive(:cloud_connector_token).and_return('self-hosted-token')
        allow(Gitlab::DuoWorkflow::Client).to receive(:cloud_connected_url).and_return('cloud.example.com:443')
      end

      it 'points at the cloud service with a cloud connector token' do
        expect(config[:CloudServiceForSelfHosted]).to match(
          Headers: a_hash_including('authorization' => 'Bearer self-hosted-token'),
          URI: 'cloud.example.com:443',
          Secure: true
        )
      end

      it 'leaves the gRPC authorization header untouched' do
        expect(config.dig(:Service, :Headers)).to include('authorization' => 'Bearer cc-token')
      end
    end
  end

  describe 'MCP session' do
    let(:passed_workflow) { workflow }

    it 'passes the session, so MCP servers can use its context' do
      config

      expect(Ai::DuoWorkflows::McpConfigService).to have_received(:new)
        .with(user, gitlab_token, hash_including(workflow: workflow))
    end
  end

  describe 'MCP enforcement namespace' do
    context 'when a project is in scope' do
      let(:passed_project) { project }

      it 'enforces on the project namespace' do
        config

        expect(Ai::DuoWorkflows::McpConfigService).to have_received(:new)
          .with(user, gitlab_token, hash_including(namespace: project.project_namespace))
      end
    end

    context 'when the namespace belongs to the validated root' do
      let(:namespace) { subgroup }

      it 'enforces on the most specific namespace' do
        config

        expect(Ai::DuoWorkflows::McpConfigService).to have_received(:new)
          .with(user, gitlab_token, hash_including(namespace: subgroup))
      end
    end

    context 'when the namespace is outside the validated root' do
      let(:namespace) { foreign_namespace }

      it 'anchors enforcement to the root namespace' do
        config

        expect(Ai::DuoWorkflows::McpConfigService).to have_received(:new)
          .with(user, gitlab_token, hash_including(namespace: root_namespace))
      end
    end
  end

  describe 'tool access policies' do
    let(:no_policies) { { allow: [], ask: [], deny: [] } }

    # The `ws` handshake has no workflow until the client sends StartWorkflowRequest, so the
    # environment has to come off the request or the surface silently resolves as web.
    describe 'which environment reaches the surface resolver' do
      using RSpec::Parameterized::TableSyntax

      let(:request_metadata) { super().with(environment: 'ide') }

      before do
        allow(Ai::ToolRules::GovernanceSurface).to receive_messages(for: nil, ungoverned?: false)
        allow(Ai::ToolRules::ResolutionService).to receive(:new).and_return(
          instance_double(Ai::ToolRules::ResolutionService, execute: ServiceResponse.success(payload: {
            pre_approved_tools: [], ask_tools: [], denied_tools: [], first_party_tools: {}
          }))
        )
      end

      # The last row is why this is not `||`: that would fall through to the request for a
      # workflow whose environment is nil, letting a caller pick the surface for a session
      # it named.
      where(:case_name, :names_a_workflow, :workflow_environment, :expected) do
        'when no workflow is named'               | false | nil  | 'ide'
        'when the named workflow carries one'     | true  | :web | 'web'
        'when the named workflow carries none'    | true  | nil  | nil
      end

      with_them do
        let(:passed_workflow) do
          next unless names_a_workflow

          build_stubbed(:duo_workflows_workflow, user: user, project: project, environment: workflow_environment)
        end

        it 'resolves the surface from that environment' do
          expect(Ai::ToolRules::GovernanceSurface).to receive(:for)
            .with(hash_including(environment: expected)).and_return(nil)

          config
        end
      end
    end

    def resolved_policies
      config

      captured_cloud_connector_args[:tool_access_policies]
    end

    context 'when governance resolves a verdict' do
      before do
        allow(Ai::ToolRules::GovernanceSurface).to receive_messages(for: :web, ungoverned?: false)
        allow(Ai::ToolRules::ResolutionService).to receive(:new).and_return(
          instance_double(Ai::ToolRules::ResolutionService, execute: resolution_result)
        )
      end

      let(:resolution_result) do
        ServiceResponse.success(payload: {
          pre_approved_tools: %w[get_issue read_file],
          ask_tools: %w[read_file],
          denied_tools: %w[run_command],
          first_party_tools: { 'mcp__duo__review' => 'ask' }
        })
      end

      it 'subtracts ask and deny verdicts from the allow list and keeps the first-party verdicts' do
        expect(resolved_policies).to eq(
          allow: %w[get_issue],
          ask: %w[read_file],
          deny: %w[run_command],
          first_party_tools: { 'mcp__duo__review' => 'ask' },
          ceiling: true
        )
      end

      context 'when duo_workflow_governance_ceiling is disabled' do
        before do
          stub_feature_flags(duo_workflow_governance_ceiling: false)
        end

        it 'leaves the ceiling out of the claim' do
          expect(resolved_policies).not_to have_key(:ceiling)
        end
      end

      context 'when duo_workflow_governance_ceiling is enabled for the project subgroup only' do
        before do
          stub_feature_flags(duo_workflow_governance_ceiling: subgroup)
        end

        it 'adds the ceiling to the claim' do
          expect(resolved_policies).to include(ceiling: true)
        end

        context 'without a workflow' do
          let(:passed_workflow) { nil }

          context 'when the request names a project in the subgroup' do
            let(:passed_project) { project }

            it 'adds the ceiling to the claim' do
              expect(resolved_policies).to include(ceiling: true)
            end
          end

          context 'when the request names no project' do
            it 'leaves the ceiling out for the root namespace' do
              expect(resolved_policies).not_to have_key(:ceiling)
            end

            context 'when the request names the subgroup' do
              let(:namespace) { subgroup }

              it 'adds the ceiling to the claim' do
                expect(resolved_policies).to include(ceiling: true)
              end
            end

            context 'when the request names a namespace outside the validated root' do
              let(:namespace) { foreign_namespace }

              before do
                stub_feature_flags(duo_workflow_governance_ceiling: [subgroup, foreign_namespace])
              end

              it 'leaves the ceiling out' do
                expect(resolved_policies).not_to have_key(:ceiling)
              end
            end
          end
        end
      end

      context 'when duo_workflow_governance_ceiling is enabled for another group only' do
        before do
          stub_feature_flags(duo_workflow_governance_ceiling: foreign_namespace)
        end

        it 'leaves the ceiling out of the claim' do
          expect(resolved_policies).not_to have_key(:ceiling)
        end
      end

      it 'hands the resolved deny list to the MCP tools header' do
        expect(mcp_config_service).to receive(:gitlab_enabled_tools).with(denied: %w[run_command]).and_return([])

        config
      end

      it 'hands the resolved deny list to the MCP server config' do
        expect(mcp_config_service).to receive(:execute).with(denied: %w[run_command]).and_return({})

        config
      end

      context 'when MCP contributes pre-approved tools' do
        let(:mcp_config_service) do
          instance_double(
            Ai::DuoWorkflows::McpConfigService,
            execute: {},
            gitlab_enabled_tools: [],
            preapproved_tool_names: %w[gitlab_search read_file]
          )
        end

        it 'appends them but still honours the ask verdict' do
          expect(resolved_policies).to include(
            allow: %w[get_issue gitlab_search],
            ask: %w[read_file],
            deny: %w[run_command],
            ceiling: true
          )
        end
      end

      context 'when the workflow has no container' do
        let(:passed_workflow) { build_stubbed(:duo_workflows_workflow, user: user, project: project) }

        before do
          allow(passed_workflow).to receive(:resource_parent).and_return(nil)
        end

        it 'stays empty, without first-party verdicts' do
          expect(resolved_policies).to eq(no_policies)
        end
      end

      context 'when resolution fails' do
        let(:resolution_result) { ServiceResponse.error(message: 'nope') }

        it 'raises instead of minting empty policies' do
          expect { config }.to raise_error(Ai::ToolRules::ResolutionService::UnresolvedError)
        end
      end

      # Flag off has to look exactly like master: no key at all, not an empty map. The flag
      # is checked for the session's root group, so enabling it elsewhere changes nothing.
      context 'when duo_cli_first_party_tools is enabled only for another root group' do
        before do
          stub_feature_flags(duo_cli_first_party_tools: foreign_namespace)
        end

        it 'sends no first_party_tools key on a governed surface' do
          expect(resolved_policies).to eq(
            allow: %w[get_issue],
            ask: %w[read_file],
            deny: %w[run_command],
            ceiling: true
          )
        end

        it 'sends no first_party_tools key on an ungoverned surface' do
          # Only this session's surface is ungoverned, so the local surface the first-party
          # verdicts resolve against does not trip ResolutionService's ungoverned guard.
          allow(Ai::ToolRules::GovernanceSurface).to receive(:for).and_return(Ai::ToolRules::GovernanceSurface::UNGOVERNED)
          allow(Ai::ToolRules::GovernanceSurface).to receive(:ungoverned?).and_call_original

          expect(resolved_policies).to eq(no_policies)
        end
      end
    end

    describe 'the promote list in the signed claim' do
      let(:passed_workflow) { create(:duo_workflows_workflow, user: user, project: project, environment: :ide) }

      def claim_for_new_connection
        captured_cloud_connector_args.clear
        described_class.new(
          user, gitlab_token,
          root_namespace: root_namespace, billing_namespace: passed_billing_namespace, namespace: namespace,
          request_metadata: request_metadata, server_capabilities: ['some_capability'],
          workflow: passed_workflow, project: passed_project
        ).execute

        captured_cloud_connector_args[:tool_access_policies]
      end

      before do
        project.project_setting.update!(duo_auto_mode_enabled: true)
      end

      it 'adds promote and changes nothing else', :aggregate_failures do
        promoted = claim_for_new_connection
        project.project_setting.update!(duo_auto_mode_enabled: false)
        unpromoted = claim_for_new_connection

        expect(promoted[:promote]).to include('run_command', 'edit_file')
        expect(unpromoted).not_to have_key(:promote)
        expect(promoted.except(:promote)).to eq(unpromoted)
      end
    end

    # DWS reads empty lists as governance inactive, but still needs to know which client
    # tools are first-party, and what an admin stored for them.
    context 'when the surface is ungoverned' do
      let_it_be(:sibling_project) { create(:project, group: subgroup) }

      let(:passed_workflow) { create(:duo_workflows_workflow, user: user, project: project, environment: :ide) }

      before do
        stub_feature_flags(duo_workflow_local_tool_governance: false, duo_cli_first_party_tools: root_namespace)
      end

      def first_party_claim(verdict)
        no_policies.merge(first_party_tools: { 'mcp__duo__review' => verdict })
      end

      it 'keeps the lists empty and sends the default without a rule' do
        expect(resolved_policies).to eq(first_party_claim('allow'))
      end

      it 'sends a stored namespace deny' do
        create(:ai_tool_rule, namespace: root_namespace, tool_name: 'mcp__duo__review', local_access: :deny)

        expect(resolved_policies).to eq(first_party_claim('deny'))
      end

      it 'sends a stored namespace ask' do
        create(:ai_tool_rule, namespace: root_namespace, tool_name: 'mcp__duo__review', local_access: :ask)

        expect(resolved_policies).to eq(first_party_claim('ask'))
      end

      it 'reads the local access, not the web access' do
        create(:ai_tool_rule, namespace: root_namespace, tool_name: 'mcp__duo__review', web_access: :deny)

        expect(resolved_policies).to eq(first_party_claim('allow'))
      end

      it "sends a stored deny on the workflow's project over a namespace allow" do
        create(:ai_tool_rule, namespace: root_namespace, tool_name: 'mcp__duo__review', local_access: :allow)
        create(:ai_tool_rule, namespace: root_namespace, project: project, tool_name: 'mcp__duo__review',
          local_access: :deny)

        expect(resolved_policies).to eq(first_party_claim('deny'))
      end

      context 'when the request names another project of the same root group' do
        let(:passed_project) { sibling_project }

        it 'lets that project tighten the verdict' do
          create(:ai_tool_rule, namespace: root_namespace, project: sibling_project, tool_name: 'mcp__duo__review',
            local_access: :deny)

          expect(resolved_policies).to eq(first_party_claim('deny'))
        end
      end
    end
  end

  describe 'resolving governance from the executed workflow' do
    let_it_be(:foreign_project) { create(:project, group: foreign_namespace) }
    let_it_be(:foreign_workflow) { create(:duo_workflows_workflow, user: user, project: foreign_project) }
    let_it_be(:namespace_workflow) do
      create(:duo_workflows_workflow, user: user, project: nil, namespace: root_namespace)
    end

    def stub_resolution(first_party_tools = { 'mcp__duo__review' => 'allow' })
      instance_double(
        Ai::ToolRules::ResolutionService,
        execute: ServiceResponse.success(
          payload: { pre_approved_tools: [], ask_tools: [], denied_tools: [], first_party_tools: first_party_tools }
        )
      )
    end

    before do
      allow(Ai::ToolRules::GovernanceSurface).to receive_messages(for: :web, ungoverned?: false)
    end

    context 'when the workflow runs outside the requested namespace' do
      let(:passed_workflow) { foreign_workflow }

      it "resolves from the workflow's own container, not the request" do
        expect(Ai::ToolRules::ResolutionService).to receive(:new)
          .with(hash_including(namespace: foreign_namespace, project: foreign_project))
          .and_return(stub_resolution)

        config
      end
    end

    context 'when the workflow is scoped to a namespace rather than a project' do
      let(:passed_workflow) { namespace_workflow }

      it 'resolves from that namespace with no project' do
        expect(Ai::ToolRules::ResolutionService).to receive(:new)
          .with(hash_including(namespace: root_namespace, project: nil))
          .and_return(stub_resolution)

        config
      end
    end

    context 'when no workflow is given' do
      let(:passed_workflow) { nil }
      let(:passed_project) { project }

      it 'falls back to the request context, as before' do
        expect(Ai::ToolRules::ResolutionService).to receive(:new)
          .with(hash_including(namespace: root_namespace, project: project, user: user))
          .and_return(stub_resolution)

        config
      end

      it 'mints a token with no workflow_id claim' do
        allow(Ai::ToolRules::ResolutionService).to receive(:new).and_return(stub_resolution)

        config

        expect(captured_cloud_connector_args[:workflow_id]).to be_nil
      end
    end

    it 'lets a requested project the workflow does not run in tighten, by re-resolving for it' do
      sibling = create(:project, group: subgroup)
      allow(service).to receive(:project).and_return(sibling)

      expect(Ai::ToolRules::ResolutionService).to receive(:new)
        .with(hash_including(project: project)).and_return(stub_resolution)
      expect(Ai::ToolRules::ResolutionService).to receive(:new)
        .with(hash_including(project: sibling)).and_return(stub_resolution)

      config
    end

    it 'keeps the most restrictive first-party verdict across the two projects' do
      sibling = create(:project, group: subgroup)
      allow(service).to receive(:project).and_return(sibling)
      allow(Ai::ToolRules::ResolutionService).to receive(:new)
        .with(hash_including(project: project)).and_return(stub_resolution('mcp__duo__review' => 'deny'))
      allow(Ai::ToolRules::ResolutionService).to receive(:new)
        .with(hash_including(project: sibling)).and_return(stub_resolution('mcp__duo__review' => 'ask'))

      config

      expect(captured_cloud_connector_args[:tool_access_policies][:first_party_tools])
        .to eq('mcp__duo__review' => 'deny')
    end

    it 'binds the minted token to the workflow' do
      allow(Ai::ToolRules::ResolutionService).to receive(:new).and_return(stub_resolution)

      config

      expect(captured_cloud_connector_args[:workflow_id]).to eq(workflow.id)
    end
  end
end
