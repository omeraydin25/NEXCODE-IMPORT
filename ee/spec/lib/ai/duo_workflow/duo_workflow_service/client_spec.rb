# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::DuoWorkflow::DuoWorkflowService::Client, feature_category: :duo_agent_platform do
  shared_examples 'returns error when service url is blank' do |method|
    context 'when duo_workflow_service_url is blank' do
      where(:duo_workflow_service_url) { [nil, '', '   '] }

      with_them do
        it 'returns an error ServiceResponse without calling the stub' do
          result = client.public_send(method)

          expect(result).to be_error
          expect(result.message).to eq('Duo Workflow service URL is not configured')
          expect(DuoWorkflowService::DuoWorkflow::Stub).not_to have_received(:new)
        end
      end
    end
  end

  let_it_be(:current_user) { create(:user) }
  let(:duo_workflow_service_url) { 'example.com:443' }
  let(:secure) { true }
  let(:feature_setting) { nil }
  let(:container) { nil }
  let(:stub) { instance_double(DuoWorkflowService::DuoWorkflow::Stub) }
  let(:request) { instance_double(DuoWorkflowService::GenerateTokenRequest) }
  let(:response) { double(token: 'a user jwt', expiresAt: 'a timestamp') }
  let(:channel_credentials) { instance_of(GRPC::Core::ChannelCredentials) }

  subject(:client) do
    described_class.new(
      duo_workflow_service_url: duo_workflow_service_url,
      current_user: current_user,
      secure: secure,
      feature_setting: feature_setting,
      container: container
    )
  end

  before do
    allow(DuoWorkflowService::DuoWorkflow::Stub).to receive(:new).with(anything, channel_credentials).and_return(stub)
    allow(stub).to receive(:generate_token).and_return(response)
    allow(DuoWorkflowService::GenerateTokenRequest).to receive(:new).and_return(request)
    allow(::CloudConnector::Tokens).to receive(:get).and_return('instance jwt')
  end

  describe '#generate_token paid credits claim' do
    subject(:claims) do
      captured = nil
      allow(::CloudConnector::Tokens).to receive(:get) do |args|
        captured = args[:extra_claims]
        'instance jwt'
      end
      client.generate_token
      captured
    end

    it 'sends the entitlement so DWS can refuse a credit-gated model' do
      expect(claims[:gitlab_paid_credit_models_allowed]).to be(true)
    end

    context 'when the namespace is not entitled' do
      before do
        allow_next_instance_of(::Ai::ModelSelection::CreditGate) do |gate|
          allow(gate).to receive(:applies?).and_return(true)
        end
      end

      it 'mints the claim as a JSON boolean false' do
        expect(claims[:gitlab_paid_credit_models_allowed]).to be(false)
      end
    end
  end

  describe '#generate_token' do
    it 'sets a deadline for the gRPC call', :freeze_time do
      client.generate_token

      expect(stub).to have_received(:generate_token)
        .with(request, metadata: anything, deadline: Time.current + described_class::GENERATE_TOKEN_TIMEOUT)
    end

    it 'sends the correct metadata hash' do
      allow(::Gitlab::AiGateway).to receive(:enabled_instance_verbose_ai_logs).and_return('true')
      expect(::CloudConnector::Tokens).to receive(:get).and_return('instance jwt')

      client.generate_token

      expect(stub).to have_received(:generate_token).with(
        request,
        metadata: {
          "authorization" => "Bearer instance jwt",
          "x-gitlab-authentication-type" => "oidc",
          "x-gitlab-client-type" => "gitlab-rails",
          "x-gitlab-instance-id" => ::Gitlab::GlobalAnonymousId.instance_id,
          "x-gitlab-realm" => ::CloudConnector.gitlab_realm,
          "x-gitlab-global-user-id" => ::Gitlab::GlobalAnonymousId.user_id(current_user),
          "x-gitlab-user-id" => current_user.id.to_s,
          "x-gitlab-version" => ::Gitlab.version_info.to_s,
          "x-gitlab-deployment-type" => "self-managed",
          "x-gitlab-enabled-feature-flags" => "",
          "x-gitlab-enabled-instance-verbose-ai-logs" => "true",
          "x-gitlab-feature-enabled-by-namespace-ids" => "",
          "x-gitlab-feature-enablement-type" => "",
          "x-gitlab-host-name" => "localhost",
          "x-gitlab-subject-type" => "human",
          "x-gitlab-billing-subject-id" => current_user.id.to_s,
          "x-gitlab-billing-subject-global-user-id" => ::Gitlab::GlobalAnonymousId.user_id(current_user),
          "x-gitlab-is-team-member" => "false",
          "x-gitlab-unit-primitive" => "duo_agent_platform",
          "x-gitlab-rails-send-start" => a_kind_of(String),
          "x-request-id" => a_kind_of(String)
        },
        deadline: anything
      )
    end

    it 'includes the authorized foundational flow ID in the request' do
      expect(DuoWorkflowService::GenerateTokenRequest.descriptor.lookup('flow_config_id')).not_to be_nil
      expect(DuoWorkflowService::GenerateTokenRequest).to receive(:new).with(
        flow_config_id: 'developer', flow_version: nil, flow_config_schema_version: nil, flow_config: nil,
        workflowID: nil
      ).and_return(request)

      client.generate_token(flow_config_id: 'developer')
    end

    it 'includes the authorized foundational flow version and schema version in the request' do
      allow(DuoWorkflowService::GenerateTokenRequest).to receive(:new).and_call_original

      client.generate_token(
        flow_config_id: 'fix_pipeline', flow_version: '1.0.0', flow_config_schema_version: 'experimental'
      )

      expect(stub).to have_received(:generate_token).with(
        an_object_having_attributes(
          flow_config_id: 'fix_pipeline', flow_version: '1.0.0', flow_config_schema_version: 'experimental'
        ),
        metadata: anything,
        deadline: anything
      )
      expect(DuoWorkflowService::GenerateTokenRequest.descriptor.lookup('flow_version').number).to eq(5)
      expect(DuoWorkflowService::GenerateTokenRequest.descriptor.lookup('flow_config_schema_version').number).to eq(6)
    end

    it 'includes the authoritative flow config in the request' do
      flow_config = { 'version' => 'v1', 'flow' => { 'entry_point' => 'agent' } }

      expect(DuoWorkflowService::GenerateTokenRequest.descriptor.lookup('flow_config').number).to eq(3)
      expect(DuoWorkflowService::GenerateTokenRequest).to receive(:new).with(
        flow_config_id: nil, flow_version: nil, flow_config_schema_version: nil,
        flow_config: Google::Protobuf::Struct.decode_json(flow_config.to_json), workflowID: nil
      ).and_return(request)

      client.generate_token(flow_config: flow_config)
    end

    it 'omits the flow ID, version, schema version, flow config and workflow ID for existing callers' do
      expect(DuoWorkflowService::GenerateTokenRequest).to receive(:new).with(
        flow_config_id: nil, flow_version: nil, flow_config_schema_version: nil, flow_config: nil, workflowID: nil
      ).and_return(request)

      client.generate_token
    end

    it 'binds the token to the workflow it is issued for' do
      expect(DuoWorkflowService::GenerateTokenRequest.descriptor.lookup('workflowID').number).to eq(4)
      expect(DuoWorkflowService::GenerateTokenRequest).to receive(:new).with(
        flow_config_id: nil, flow_version: nil, flow_config_schema_version: nil, flow_config: nil, workflowID: '42'
      ).and_return(request)

      client.generate_token(workflow_id: 42)
    end

    context 'when a feature setting is provided' do
      let(:feature_setting) { create(:ai_feature_setting, :code_completions, provider: :self_hosted) }

      it 'forwards feature_setting to Gitlab::AiGateway.cloud_connector_token' do
        expect(::Gitlab::AiGateway).to receive(:cloud_connector_token)
          .with(:duo_agent_platform, current_user, hash_including(feature_setting: feature_setting))
          .and_return('instance jwt')

        client.generate_token
      end
    end

    it 'returns a success ServiceResponse with token and expires_at' do
      result = client.generate_token

      expect(result).to be_success
      expect(result.message).to eq('JWT Generated')
      expect(result.payload[:token]).to eq('a user jwt')
      expect(result.payload[:expires_at]).to eq('a timestamp')
    end

    context 'when secure is false' do
      let(:secure) { false }
      let(:channel_credentials) { :this_channel_is_insecure }

      it 'calls with insecure channel credentials' do
        result = client.generate_token

        expect(result).to be_success
      end
    end

    it_behaves_like 'returns error when service url is blank', :generate_token

    context 'when an error occurs' do
      before do
        allow(stub).to receive(:generate_token).and_raise(StandardError.new('Test error'))
      end

      it 'returns an error ServiceResponse' do
        result = client.generate_token

        expect(result).to be_error
        expect(result.message).to eq('Test error')
      end
    end

    context 'when the gRPC call exceeds its deadline' do
      before do
        allow(stub).to receive(:generate_token).and_raise(GRPC::DeadlineExceeded.new('Deadline Exceeded'))
      end

      it 'returns an error ServiceResponse and logs the timeout' do
        expect(Gitlab::AppLogger).to receive(:error)
          .with("DWS GenerateToken timed out after #{described_class::GENERATE_TOKEN_TIMEOUT}s: 4:Deadline Exceeded")

        result = client.generate_token

        expect(result).to be_error
        expect(result.message).to eq('4:Deadline Exceeded')
      end
    end

    context 'when the flow config cannot be encoded' do
      before do
        allow(Google::Protobuf::Struct).to receive(:decode_json)
          .and_raise(Google::Protobuf::ParseError.new('Invalid JSON'))
      end

      it 'returns an error ServiceResponse without calling the stub' do
        expect(stub).not_to receive(:generate_token)

        result = client.generate_token(flow_config: { 'version' => 'v1' })

        expect(result).to be_error
        expect(result.message).to eq('Invalid JSON')
      end
    end

    context 'when the user is a GitLab team member' do
      before do
        allow_next_instance_of(::Gitlab::Tracking::StandardContext) do |instance|
          allow(instance).to receive(:gitlab_team_member?).and_return(true)
        end
      end

      it 'adds extra claims into the CloudConnector token' do
        expect(::CloudConnector::Tokens)
          .to receive(:get)
          .with(hash_including(extra_claims: hash_including(
            gitlab_team_member: true, skip_usage_cutoff: true,
            gitlab_paid_credit_models_allowed: true,
            tool_access_policies: '{"allow":[],"ask":[],"deny":[]}',
            binds_workflow: true
          )))
          .and_return('instance jwt')

        client.generate_token
      end
    end

    context 'when the user is not a GitLab team member' do
      before do
        allow_next_instance_of(::Gitlab::Tracking::StandardContext) do |instance|
          allow(instance).to receive(:gitlab_team_member?).and_return(false)
        end
      end

      it 'adds extra claims into the CloudConnector token' do
        expect(::CloudConnector::Tokens)
          .to receive(:get)
          .with(hash_including(extra_claims: hash_including(
            gitlab_team_member: false, skip_usage_cutoff: false,
            gitlab_paid_credit_models_allowed: true,
            tool_access_policies: '{"allow":[],"ask":[],"deny":[]}',
            binds_workflow: true
          )))
          .and_return('instance jwt')

        client.generate_token
      end
    end

    context 'when the current_user is nil' do
      let(:current_user) { nil }

      it 'handles the extra claims in the CloudConnector token' do
        expect(::CloudConnector::Tokens)
          .to receive(:get)
          .with(hash_including(extra_claims: hash_including(
            gitlab_team_member: false, skip_usage_cutoff: false,
            gitlab_paid_credit_models_allowed: true,
            tool_access_policies: '{"allow":[],"ask":[],"deny":[]}',
            binds_workflow: true
          )))
          .and_return('instance jwt')

        client.generate_token
      end
    end

    context 'when the resolution service returned ask tools' do
      let(:client) do
        described_class.new(
          duo_workflow_service_url: duo_workflow_service_url,
          current_user: current_user,
          secure: secure,
          pre_approved_tools: ['list_issues'],
          denied_tools: ['create_work_item'],
          ask_tools: ['run_command']
        )
      end

      it 'carries all three lists in the tool_access_policies claim' do
        expect(::CloudConnector::Tokens)
          .to receive(:get)
          .with(hash_including(extra_claims: hash_including(
            tool_access_policies: '{"allow":["list_issues"],"ask":["run_command"],"deny":["create_work_item"]}'
          )))
          .and_return('instance jwt')

        client.generate_token
      end
    end

    context 'when the ceiling is requested' do
      let(:client) do
        described_class.new(
          duo_workflow_service_url: duo_workflow_service_url,
          current_user: current_user,
          secure: secure,
          pre_approved_tools: ['list_issues'],
          ceiling: true
        )
      end

      it 'carries the ceiling inside the signed tool_access_policies claim' do
        expect(::CloudConnector::Tokens)
          .to receive(:get)
          .with(hash_including(extra_claims: hash_including(
            tool_access_policies: '{"allow":["list_issues"],"ask":[],"deny":[],"ceiling":true}'
          )))
          .and_return('instance jwt')

        client.generate_token
      end
    end

    context 'when a container is provided' do
      let_it_be(:project) { create(:project) }
      let(:container) { project }

      it 'scopes governing_namespace to the container', :request_store do
        expect_next_instance_of(::Ai::UserAuthorizer) do |authorizer|
          expect(authorizer).to receive(:governing_namespace).with(container).and_call_original
        end

        client.generate_token
      end
    end

    context 'when a subject is provided' do
      let_it_be(:service_account) { create(:user, :service_account) }

      subject(:client) do
        described_class.new(
          duo_workflow_service_url: duo_workflow_service_url,
          current_user: current_user,
          subject: service_account,
          secure: secure
        )
      end

      it 'binds the subject into the token and the subject type header' do
        expect(::CloudConnector::Tokens).to receive(:get)
          .with(hash_including(resource: current_user, subject: service_account))
          .and_return('instance jwt')

        client.generate_token

        expect(stub).to have_received(:generate_token).with(
          request,
          metadata: hash_including(
            'x-gitlab-user-id' => current_user.id.to_s,
            'x-gitlab-subject-type' => 'service_account'
          ),
          deadline: anything
        )
      end
    end

    context 'when no subject is provided' do
      it 'uses the current user as the subject' do
        expect(::CloudConnector::Tokens).to receive(:get)
          .with(hash_including(resource: current_user, subject: current_user))
          .and_return('instance jwt')

        client.generate_token
      end
    end

    context 'when no container is provided' do
      it 'resolves governing_namespace without a scope', :request_store do
        expect_next_instance_of(::Ai::UserAuthorizer) do |authorizer|
          expect(authorizer).to receive(:governing_namespace).with(nil).and_call_original
        end

        client.generate_token
      end
    end

    context 'when propagating the root namespace claim' do
      let_it_be(:governing_namespace) { create(:group) }

      before do
        allow_next_instance_of(::Ai::UserAuthorizer) do |authorizer|
          allow(authorizer).to receive(:governing_namespace).and_return(governing_namespace)
        end
      end

      context 'when gitlab_com_subscriptions SaaS feature is available', :saas_gitlab_com_subscriptions do
        it 'includes gitlab_root_namespace_id in the CloudConnector extra claims' do
          expect(::CloudConnector::Tokens)
            .to receive(:get)
            .with(hash_including(extra_claims: hash_including(gitlab_root_namespace_id: governing_namespace.id)))
            .and_return('instance jwt')

          client.generate_token
        end
      end

      context 'when gitlab_com_subscriptions SaaS feature is not available' do
        before do
          stub_saas_features(gitlab_com_subscriptions: false)
        end

        it 'does not include gitlab_root_namespace_id in the CloudConnector extra claims' do
          expect(::CloudConnector::Tokens)
            .to receive(:get)
            .with(hash_including(extra_claims: hash_excluding(:gitlab_root_namespace_id)))
            .and_return('instance jwt')

          client.generate_token
        end
      end

      context 'when the user has no governing namespace' do
        before do
          allow_next_instance_of(::Ai::UserAuthorizer) do |authorizer|
            allow(authorizer).to receive(:governing_namespace).and_return(nil)
          end
          stub_saas_features(gitlab_com_subscriptions: true)
        end

        it 'does not raise and omits the root namespace claim' do
          expect(::CloudConnector::Tokens)
            .to receive(:get)
            .with(hash_including(extra_claims: hash_excluding(:gitlab_root_namespace_id)))
            .and_return('instance jwt')

          expect { client.generate_token }.not_to raise_error
        end
      end
    end

    context 'when response does not have server_capabilities method (backward compatibility)' do
      let(:legacy_response) { double(token: 'a user jwt', expiresAt: 'a timestamp') }

      before do
        allow(stub).to receive(:generate_token).and_return(legacy_response)
      end

      it 'returns success with empty capabilities array' do
        result = client.generate_token

        expect(result).to be_success
        expect(result.payload[:capabilities]).to eq([])
      end
    end

    context 'when response has server_capabilities method' do
      let(:modern_response) do
        double(
          token: 'a user jwt',
          expiresAt: 'a timestamp',
          server_capabilities: %w[advanced_search tool_call_approval]
        )
      end

      before do
        allow(stub).to receive(:generate_token).and_return(modern_response)
      end

      it 'returns success with capabilities from response' do
        result = client.generate_token

        expect(result).to be_success
        expect(result.payload[:capabilities]).to eq(%w[advanced_search tool_call_approval])
      end
    end
  end

  describe '#track_self_hosted_client_event' do
    let(:request_id) { 'req-123' }
    let(:feature_qualified_name) { 'code_suggestions' }
    let(:event) { instance_double(DuoWorkflowService::TrackSelfHostedClientEvent) }
    let(:responses) { [double('TrackSelfHostedAction')] } # rubocop:disable RSpec/VerifiedDoubles -- instance_double keeps raising error

    before do
      allow(DuoWorkflowService::TrackSelfHostedClientEvent).to receive(:new).and_return(event)
      allow(stub).to receive(:track_self_hosted_execute_workflow).and_return(responses)
      allow(::CloudConnector::Tokens).to receive_messages(get: 'derived-token', cloud_connector_token: 'instance-jwt')
    end

    it 'builds the event with correct fields' do
      expect(DuoWorkflowService::TrackSelfHostedClientEvent).to receive(:new).with(
        requestID: request_id,
        workflowID: request_id,
        featureQualifiedName: feature_qualified_name,
        featureAiCatalogItem: false
      )

      client.track_self_hosted_client_event(
        request_id: request_id,
        feature_qualified_name: feature_qualified_name
      )
    end

    it 'sends the event array and consumes the response' do
      expect(stub).to receive(:track_self_hosted_execute_workflow).with([event], metadata: anything)

      result = client.track_self_hosted_client_event(
        request_id: request_id,
        feature_qualified_name: feature_qualified_name
      )

      expect(result).to be_success
      expect(result.message).to eq('Billing event tracked')
    end

    it 'passes feature_ai_catalog_item when provided' do
      expect(DuoWorkflowService::TrackSelfHostedClientEvent).to receive(:new).with(
        hash_including(featureAiCatalogItem: true)
      )

      client.track_self_hosted_client_event(
        request_id: request_id,
        feature_qualified_name: feature_qualified_name,
        feature_ai_catalog_item: true
      )
    end

    it 'authenticates the cloud billing stream with the CustomersDot-issued instance JWT' do
      client.track_self_hosted_client_event(request_id: request_id, feature_qualified_name: feature_qualified_name)

      expect(stub).to have_received(:track_self_hosted_execute_workflow)
        .with([event], metadata: hash_including('authorization' => 'Bearer instance-jwt'))
    end

    it 'does not issue a self-signed token' do
      expect(::CloudConnector::Tokens).not_to receive(:get)

      client.track_self_hosted_client_event(request_id: request_id, feature_qualified_name: feature_qualified_name)
    end

    context 'when the CustomersDot-issued instance JWT is unavailable' do
      before do
        allow(::CloudConnector::Tokens).to receive(:cloud_connector_token).and_return(nil)
      end

      it 'returns an error without falling back to a self-signed token', :aggregate_failures do
        expect(::CloudConnector::Tokens).not_to receive(:get)

        result = client.track_self_hosted_client_event(
          request_id: request_id,
          feature_qualified_name: feature_qualified_name
        )

        expect(result).to be_error
        expect(result.message).to eq('CustomersDot-issued instance JWT is unavailable')
        expect(stub).not_to have_received(:track_self_hosted_execute_workflow)
      end
    end

    context 'when the stub raises' do
      before do
        allow(stub).to receive(:track_self_hosted_execute_workflow).and_raise(StandardError, 'network error')
      end

      it 'returns an error ServiceResponse' do
        result = client.track_self_hosted_client_event(
          request_id: request_id,
          feature_qualified_name: feature_qualified_name
        )

        expect(result).to be_error
        expect(result.message).to eq('network error')
      end
    end
  end

  describe '#list_tools' do
    let(:list_response) { double('ListToolsResponse') } # rubocop:disable RSpec/VerifiedDoubles -- instance_double keeps raising error

    before do
      allow(stub).to receive(:list_tools).and_return(list_response)
      allow(Google::Protobuf).to receive(:encode_json).with(list_response)
        .and_return('{"tools":[{"name":"foo"}],"evalDataset":{"count":1}}')
    end

    it 'returns success with sliced tools and evalDataset' do
      result = client.list_tools

      expect(result).to be_success
      expect(result.message).to eq('Tools listed')
      expect(result.payload).to eq({ 'tools' => [{ 'name' => 'foo' }], 'evalDataset' => { 'count' => 1 } })
    end

    it 'sets a deadline for the gRPC call', :freeze_time do
      client.list_tools

      expect(stub).to have_received(:list_tools).with(
        an_instance_of(DuoWorkflowService::ListToolsRequest),
        metadata: anything,
        deadline: Time.current + described_class::LIST_TOOLS_TIMEOUT
      )
    end

    context 'when the gRPC call exceeds its deadline' do
      before do
        allow(stub).to receive(:list_tools).and_raise(GRPC::DeadlineExceeded.new('Deadline Exceeded'))
      end

      it 'returns an error ServiceResponse' do
        result = client.list_tools

        expect(result).to be_error
        expect(result.message).to eq('4:Deadline Exceeded')
      end
    end

    it_behaves_like 'returns error when service url is blank', :list_tools

    it 'returns error when stub raises' do
      allow(stub).to receive(:list_tools).and_raise(StandardError, 'boom')

      result = client.list_tools

      expect(result).to be_error
      expect(result.message).to eq('boom')
    end
  end

  describe '#list_capabilities' do
    let(:capability_without_metadata) { double(name: 'tool_call_approval', metadata: '') }
    let(:capability_with_metadata) { double(name: 'duo_developer', metadata: '{"flow_version":"2.0.0"}') }
    let(:list_response) { double(capabilities: [capability_without_metadata, capability_with_metadata]) }

    before do
      allow(stub).to receive(:list_capabilities).and_return(list_response)
    end

    it 'returns success with capability names and parsed metadata' do
      result = client.list_capabilities

      expect(result).to be_success
      expect(result.message).to eq('Capabilities listed')
      expect(result.payload[:capabilities]).to eq(
        [
          { name: 'tool_call_approval', metadata: nil },
          { name: 'duo_developer', metadata: { 'flow_version' => '2.0.0' } }
        ]
      )
    end

    it 'sets a deadline for the gRPC call', :freeze_time do
      client.list_capabilities

      expect(stub).to have_received(:list_capabilities).with(
        an_instance_of(DuoWorkflowService::ListCapabilitiesRequest),
        metadata: anything,
        deadline: Time.current + described_class::LIST_CAPABILITIES_TIMEOUT
      )
    end

    context 'when the gRPC call exceeds its deadline' do
      before do
        allow(stub).to receive(:list_capabilities).and_raise(GRPC::DeadlineExceeded.new('Deadline Exceeded'))
      end

      it 'returns an error ServiceResponse' do
        result = client.list_capabilities

        expect(result).to be_error
        expect(result.message).to eq('4:Deadline Exceeded')
      end
    end

    it_behaves_like 'returns error when service url is blank', :list_capabilities

    it 'returns error when stub raises' do
      allow(stub).to receive(:list_capabilities).and_raise(StandardError, 'boom')

      result = client.list_capabilities

      expect(result).to be_error
      expect(result.message).to eq('boom')
    end
  end

  describe '#validate_flow_config' do
    let(:flow_config) { { 'version' => 'v1', 'environment' => 'ambient' } }
    let(:valid_response) { double(valid: true, errors: []) }
    let(:invalid_response) { double(valid: false, errors: ['Component missing input variables: goal']) }

    before do
      allow(stub).to receive(:validate_flow_config).and_return(valid_response)
    end

    context 'when the flow config is valid' do
      it 'returns a success ServiceResponse' do
        result = client.validate_flow_config(flow_config: flow_config)

        expect(result).to be_success
      end
    end

    context 'when the flow config is invalid' do
      before do
        allow(stub).to receive(:validate_flow_config).and_return(invalid_response)
      end

      it 'returns an error ServiceResponse with the validation errors' do
        result = client.validate_flow_config(flow_config: flow_config)

        expect(result).to be_error
        expect(result.message).to eq(['Component missing input variables: goal'])
        expect(result.reason).to eq(described_class::ERROR_REASON_INVALID_FLOW_CONFIG)
      end
    end

    context 'when duo_workflow_service_url is blank' do
      where(:duo_workflow_service_url) { [nil, '', '   '] }

      with_them do
        it 'returns an error ServiceResponse without calling the stub' do
          result = client.validate_flow_config(flow_config: flow_config)

          expect(result).to be_error
          expect(result.message).to eq('Duo Workflow service URL is not configured')
          expect(result.reason).to eq(described_class::ERROR_REASON_SERVICE_UNAVAILABLE)
          expect(DuoWorkflowService::DuoWorkflow::Stub).not_to have_received(:new)
        end
      end
    end

    context 'when the flow config is blank' do
      where(:flow_config) { [nil, {}] }

      with_them do
        it 'returns an invalid-config error' do
          result = client.validate_flow_config(flow_config: flow_config)

          expect(result).to be_error
          expect(result.message).to eq('Flow definition is missing and cannot be validated')
          expect(result.reason).to eq(described_class::ERROR_REASON_INVALID_FLOW_CONFIG)
        end
      end
    end

    context 'when the gRPC call raises an error' do
      before do
        allow(stub).to receive(:validate_flow_config).and_raise(StandardError.new('connection refused'))
      end

      it 'returns a user-friendly error message' do
        result = client.validate_flow_config(flow_config: flow_config)

        expect(result).to be_error
        expect(result.message).to eq(
          'Unable to validate flow configuration. Duo Workflow Service is currently unavailable.'
        )
        expect(result.reason).to eq(described_class::ERROR_REASON_SERVICE_UNAVAILABLE)
      end

      it 'logs the error to AppLogger' do
        expect(Gitlab::AppLogger).to receive(:error).with('DWS ValidateFlowConfig failed: connection refused')

        client.validate_flow_config(flow_config: flow_config)
      end
    end
  end
end
