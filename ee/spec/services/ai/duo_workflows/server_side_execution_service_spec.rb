# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::DuoWorkflows::ServerSideExecutionService, feature_category: :duo_agent_platform do
  using RSpec::Parameterized::TableSyntax

  let_it_be_with_reload(:project) { create(:project) }
  let_it_be(:user) { create(:user, developer_of: project) }

  let_it_be_with_reload(:workflow) do
    create(:duo_workflows_workflow, :running, :agentic_chat, user: user, project: project)
  end

  let(:goal) { 'What does this project do?' }
  let(:approval) { nil }
  let(:context) { {} }
  let(:token) { 'oauth-token-123' }
  let(:token_result) do
    ServiceResponse.success(payload: { oauth_access_token: instance_double(OauthAccessToken, plaintext_token: token) })
  end

  let(:status_code) { 200 }
  let(:response_headers) { {} }
  let(:response) do
    instance_double(HTTParty::Response, success?: status_code < 400, code: status_code, headers: response_headers)
  end

  let(:flow_config) { { flow_config_id: 'chat', flow_config_schema_version: nil, flow_version: '^1.0.0' } }

  subject(:service) do
    described_class.new(workflow: workflow, goal: goal, approval: approval, context: context)
  end

  # Gitlab::HTTP yields HTTParty::ResponseFragment, which carries the status code
  # alongside the bytes, and a fragment is not necessarily one action: that is
  # what most of the streaming examples are about.
  def fragment(text)
    HTTParty::ResponseFragment.new(text, instance_double(Net::HTTPResponse, code: status_code.to_s), nil)
  end

  def stub_execute_endpoint(*texts)
    stub = allow(Gitlab::HTTP).to receive(:post)
    texts.each { |text| stub = stub.and_yield(fragment(text)) }
    stub.and_return(response)
  end

  before do
    stub_const("#{described_class}::STATUS_POLL_INTERVAL", 0)

    allow_next_instance_of(Ai::DuoWorkflows::WorkflowContextGenerationService) do |context_service|
      allow(context_service).to receive(:generate_oauth_token).and_return(token_result)
    end

    allow(Ai::DuoWorkflows::FoundationalFlowStartParamsResolver).to receive(:call).and_return(flow_config)

    stub_execute_endpoint
  end

  describe '#execute' do
    it 'builds the context service on the web surface without a container, so no tool rules resolve' do
      expect(Ai::DuoWorkflows::WorkflowContextGenerationService).to receive(:new)
        .with(
          a_hash_including(surface: ::Ai::ToolRules::GovernanceSurface::WEB)
            .and(satisfy { |args| !args.key?(:container) })
        ).and_call_original

      service.execute
    end

    context 'when minting the oauth token fails' do
      let(:token_result) { ServiceResponse.error(message: 'nope') }

      it 'returns an error without calling Workhorse' do
        expect(Gitlab::HTTP).not_to receive(:post)

        result = service.execute

        expect(result).to be_error
        expect(result.reason).to eq(:execute_workflow_failed)
      end
    end

    context 'when the turn ends' do
      before do
        workflow.require_input!
      end

      it 'returns success with the reloaded workflow' do
        result = service.execute

        expect(result).to be_success
        expect(result.payload[:workflow]).to eq(workflow)
      end

      it 'binds the GitLab API token to the workflow' do
        expect_next_instance_of(
          Ai::DuoWorkflows::WorkflowContextGenerationService, hash_including(workflow_id: workflow.id)
        ) do |context_service|
          allow(context_service).to receive(:generate_oauth_token).and_return(token_result)
        end

        expect(service.execute).to be_success
      end

      it 'requests the server-side execution endpoint with the expected query and headers',
        :aggregate_failures do
        service.execute

        expected_url = "#{Gitlab.config.gitlab.url}/api/v4/ai/duo_workflows/workflows/#{workflow.id}/execute"

        expect(Gitlab::HTTP).to have_received(:post).with(
          expected_url,
          hash_including(
            query: {
              project_id: project.id,
              root_namespace_id: project.root_ancestor.id,
              workflow_definition: 'chat',
              environment: workflow.environment,
              client_type: described_class::CLIENT_TYPE
            },
            headers: {
              'Content-Type' => 'application/json',
              'Authorization' => "Bearer #{token}"
            },
            allow_local_requests: true,
            open_timeout: described_class::OPEN_TIMEOUT,
            read_timeout: described_class::READ_TIMEOUT,
            stream_body: true
          )
        )
      end

      context 'when the turn has the user IP' do
        let(:ip_address) { '203.0.113.7' }
        let(:client_ip_header) { Ai::DuoWorkflows::ExecuteClientIp::HEADER }

        around do |example|
          Gitlab::IpAddressState.with(ip_address) { example.run }
        end

        it 'sends it signed for the workflow and its user' do
          service.execute

          expect(Gitlab::HTTP).to have_received(:post) do |_url, options|
            verified = Ai::DuoWorkflows::ExecuteClientIp.verify(
              options[:headers][client_ip_header], workflow_id: workflow.id, user: user
            )

            expect(verified.payload).to eq(ip: ip_address)
          end
        end

        context 'when duo_workflow_execute_forward_client_ip is disabled' do
          before do
            stub_feature_flags(duo_workflow_execute_forward_client_ip: false)
          end

          it 'does not send it' do
            service.execute

            expect(Gitlab::HTTP).to have_received(:post)
              .with(anything, hash_including(headers: hash_excluding(client_ip_header)))
          end
        end
      end

      it 'sends a StartWorkflowRequest body with the goal and the resolved flow config' do
        service.execute

        expect(Gitlab::HTTP).to have_received(:post) do |_url, options|
          body = Gitlab::Json::SafeParser.parse(options[:body])

          expect(body).to eq(
            'goal' => goal,
            'workflowDefinition' => 'chat',
            'clientVersion' => described_class::CLIENT_VERSION,
            'flowConfigId' => 'chat',
            'flowVersion' => '^1.0.0'
          )
        end
      end

      context 'when the session recorded the version it runs' do
        before do
          workflow.update!(
            flow_metadata_json: { flow_id: 'chat', flow_version: '1.0.0', flow_version_constraint: '^1.0.0' }.to_json
          )
        end

        it 'requests that version' do
          service.execute

          expect(Gitlab::HTTP).to have_received(:post) do |_url, options|
            expect(Gitlab::Json::SafeParser.parse(options[:body])).to include('flowVersion' => '1.0.0')
          end
        end
      end

      context 'with a custom agent' do
        let(:agent_version) { create(:ai_catalog_agent_version) }
        let(:agent_config) { { 'version' => 'v1', 'environment' => 'chat-partial', 'components' => [] } }
        let(:config_result) { ServiceResponse.success(payload: { flow_config: agent_config.to_yaml }) }
        let(:config_service) { instance_double(::Ai::Catalog::Agents::BuildFlowConfigService, execute: config_result) }

        before do
          workflow.update!(ai_catalog_item_version: agent_version)

          allow(::Ai::Catalog::Agents::BuildFlowConfigService).to receive(:new).with(
            project: agent_version.item.project,
            current_user: user,
            params: { agent_version: agent_version, flow_config_type: 'chat' }
          ).and_return(config_service)
        end

        it 'sends the config web chat sends for the agent, in place of the chat flow config' do
          service.execute

          expect(Gitlab::HTTP).to have_received(:post) do |_url, options|
            body = Gitlab::Json::SafeParser.parse(options[:body])

            expect(body).to include('flowConfig' => agent_config, 'flowConfigSchemaVersion' => 'v1')
            expect(body).not_to include('flowConfigId', 'flowVersion')
          end
        end

        context 'when the config cannot be built, for example because the user lost access to the agent' do
          let(:config_result) { ServiceResponse.error(message: 'You have insufficient permissions') }

          it 'returns an error without calling Workhorse', :aggregate_failures do
            expect(Gitlab::HTTP).not_to receive(:post)

            result = service.execute

            expect(result).to be_error
            expect(result.reason).to eq(:execute_workflow_failed)
          end
        end
      end

      context 'with an approval payload' do
        let(:approval) { { 'approval' => {} } }

        it 'includes it in the request body' do
          service.execute

          expect(Gitlab::HTTP).to have_received(:post) do |_url, options|
            expect(Gitlab::Json::SafeParser.parse(options[:body])['approval']).to eq(approval)
          end
        end
      end

      context 'with client context' do
        let(:context) { { client_context: 'Slack context' } }

        it 'sends it as the only envelope, in the shape the StartWorkflowRequest proto decodes' do
          service.execute

          expect(Gitlab::HTTP).to have_received(:post) do |_url, options|
            expect(Gitlab::Json::SafeParser.parse(options[:body])['additional_context']).to eq([
              {
                'category' => 'agent_platform_client_context',
                'content' => '{"content":"Slack context"}',
                'metadata' => '{"version":"1.0.0"}'
              }
            ])
          end
        end
      end

      context 'with trigger and caller context' do
        let(:context) do
          {
            event_type: 'mention',
            triggering_conversation: 'Why is it red?',
            additional_context: [{ 'Category' => 'pipeline', 'Content' => 'job 42 failed', 'Metadata' => {} }]
          }
        end

        it 'sends them as envelopes alongside each other', :aggregate_failures do
          service.execute

          expect(Gitlab::HTTP).to have_received(:post) do |_url, options|
            categories = Gitlab::Json::SafeParser.parse(options[:body])['additional_context'].pluck('category')

            expect(categories).to contain_exactly('pipeline', 'agent_platform_trigger_context')
          end
        end
      end

      context 'with a foundational flow that has its own feature and resource' do
        let_it_be(:merge_request) { create(:merge_request, source_project: project) }
        let_it_be_with_reload(:workflow) do
          create(:duo_workflows_workflow, :running, user: user, project: project,
            workflow_definition: 'recommend_reviewers/v1', merge_request: merge_request)
        end

        let(:additional_context) { [{ 'Category' => 'pipeline', 'Content' => 'job 42 failed', 'Metadata' => {} }] }
        let(:context) { { additional_context: additional_context } }

        it 'sends the feature setting name that pre-authorization selects the model by' do
          service.execute

          expect(Gitlab::HTTP).to have_received(:post) do |_url, options|
            expect(options[:headers]).to include(
              described_class::FEATURE_SETTING_NAME_HEADER => 'recommend_reviewers_assign'
            )
          end
        end

        it 'sends the resource and flow context' do
          service.execute

          expect(Gitlab::HTTP).to have_received(:post) do |_url, options|
            categories = Gitlab::Json::SafeParser.parse(options[:body])['additional_context'].pluck('category')

            expect(categories).to contain_exactly(
              'pipeline', 'agent_platform_resource_context', 'agent_platform_recommend_reviewers_context'
            )
          end
        end
      end

      context 'with a code review flow on a project that defaults to standard reviews' do
        let_it_be(:merge_request) { create(:merge_request, source_project: project) }
        let_it_be_with_reload(:workflow) do
          create(:duo_workflows_workflow, :running, user: user, project: project,
            workflow_definition: 'code_review/v1', merge_request: merge_request)
        end

        before do
          stub_feature_flags(duo_code_review_standard_flow: [user, project.root_ancestor])
          stub_application_setting(instance_level_ai_beta_features_enabled: true)
          project.project_setting.update!(duo_code_review_default_depth: 'standard')
        end

        it 'sends the standard feature setting name' do
          service.execute

          expect(Gitlab::HTTP).to have_received(:post) do |_url, options|
            expect(options[:headers]).to include(
              described_class::FEATURE_SETTING_NAME_HEADER => 'review_merge_request_dap_standard'
            )
          end
        end
      end

      context 'with a foundational flow that has only the default feature' do
        let_it_be_with_reload(:workflow) do
          create(:duo_workflows_workflow, :running, user: user, project: project,
            workflow_definition: 'slack_assistant/v1')
        end

        it 'leaves pre-authorization on its agentic chat fallback' do
          service.execute

          expect(Gitlab::HTTP).to have_received(:post) do |_url, options|
            expect(options[:headers]).not_to have_key(described_class::FEATURE_SETTING_NAME_HEADER)
          end
        end
      end
    end

    context 'when asking for a detached run' do
      subject(:service) do
        described_class.new(workflow: workflow, goal: goal, approval: approval, context: context, detached: true)
      end

      it 'asks for it in the query, which Rails pre-authorization reads' do
        service.execute

        expect(Gitlab::HTTP).to have_received(:post).with(anything, hash_including(
          query: hash_including(detached: true)
        ))
      end

      context 'when Workhorse accepts the run' do
        let(:status_code) { 202 }

        it 'returns success while the workflow is still running', :aggregate_failures do
          expect(workflow).not_to receive(:reset)

          result = service.execute

          expect(result).to be_success
          expect(result.payload).to eq(workflow: workflow, detached: true)
        end
      end

      # Pre-authorization did not grant it, so Workhorse streams the turn as usual.
      context 'when Workhorse streams the turn instead' do
        it 'waits for the turn to end', :aggregate_failures do
          workflow.require_input!

          result = service.execute

          expect(result).to be_success
          expect(result.payload).not_to have_key(:detached)
        end
      end

      context 'when Workhorse rejects the request' do
        let(:status_code) { 503 }

        it 'returns an error', :aggregate_failures do
          result = service.execute

          expect(result).to be_error
          expect(result.reason).to eq(:workhorse_unavailable)
        end
      end
    end

    context 'when the workflow pauses for the user, goes idle, or finishes' do
      where(:transition) { %i[require_input! require_plan_approval! require_tool_call_approval! idle! finish!] }

      with_them do
        it 'returns success' do
          workflow.public_send(transition)

          expect(service.execute).to be_success
        end
      end
    end

    context 'when the stream ends while the workflow is still running' do
      it 'polls a few times and then returns a :flow_failed error', :aggregate_failures do
        expect(workflow).to receive(:reset).exactly(described_class::STATUS_POLL_ATTEMPTS).times.and_call_original

        result = service.execute

        expect(result).to be_error
        expect(result.reason).to eq(:flow_failed)
      end
    end

    context 'when the workflow ended failed' do
      before do
        workflow.drop!
      end

      it 'returns a :flow_failed error without exhausting the poll attempts', :aggregate_failures do
        expect(workflow).to receive(:reset).once.and_call_original

        result = service.execute

        expect(result).to be_error
        expect(result.reason).to eq(:flow_failed)
      end
    end

    context 'when streaming actions back' do
      before do
        workflow.require_input!
      end

      it 'yields once per action and skips keepalive lines' do
        stub_execute_endpoint(%({"a":1}\n), "\n", %({"b":2}\n))

        expect { |block| service.execute(&block) }.to yield_control.twice
      end

      it 'yields once for an action split across fragments' do
        stub_execute_endpoint('{"a":', '1}', "\n")

        expect { |block| service.execute(&block) }.to yield_control.once
      end

      it 'yields once per action when a fragment carries several' do
        stub_execute_endpoint(%({"a":1}\n{"b":2}\n{"c":3}\n))

        expect { |block| service.execute(&block) }.to yield_control.thrice
      end

      it 'does not yield for an action that is still incomplete when the stream ends' do
        stub_execute_endpoint('{"a":')

        expect { |block| service.execute(&block) }.not_to yield_control
      end

      it 'does not require a block' do
        stub_execute_endpoint(%({"a":1}\n))

        expect(service.execute).to be_success
      end

      it 'keeps the turn going and tracks the error when the block raises', :aggregate_failures do
        stub_execute_endpoint(%({"a":1}\n{"b":2}\n))
        error = StandardError.new('slack is down')

        expect(::Gitlab::ErrorTracking).to receive(:track_exception).with(error, workflow_id: workflow.id).twice

        expect(service.execute { raise error }).to be_success
      end
    end

    context 'when Workhorse rejects the request before streaming' do
      where(:status_code, :reason) do
        409 | :workflow_locked
        403 | :forbidden
        503 | :workhorse_unavailable
        400 | :execute_workflow_failed
        502 | :execute_workflow_failed
      end

      with_them do
        it 'returns the matching error reason', :aggregate_failures do
          result = service.execute

          expect(result).to be_error
          expect(result.reason).to eq(reason)
        end

        it 'does not report an error body as progress' do
          stub_execute_endpoint(%({"message":"nope"}\n))

          expect { |block| service.execute(&block) }.not_to yield_control
        end
      end

      context 'when pre-authorization says the IP restriction refused the request' do
        let(:status_code) { 403 }
        let(:response_headers) { { Ai::DuoWorkflows::RefusalReason::HEADER => 'ip_restricted' } }

        it 'returns :ip_restricted' do
          expect(service.execute.reason).to eq(:ip_restricted)
        end

        context 'when Workhorse refuses with another status' do
          let(:status_code) { 409 }

          it 'keeps the status reason' do
            expect(service.execute.reason).to eq(:workflow_locked)
          end
        end
      end

      context 'when pre-authorization refuses for another reason' do
        let(:status_code) { 403 }
        let(:response_headers) { { Ai::DuoWorkflows::RefusalReason::HEADER => 'something_else' } }

        it 'returns :forbidden' do
          expect(service.execute.reason).to eq(:forbidden)
        end
      end
    end

    context 'when the connection fails before anything is streamed' do
      before do
        allow(Gitlab::HTTP).to receive(:post).and_raise(Net::ReadTimeout)
      end

      it 'tracks the exception and returns an error', :aggregate_failures do
        expect(::Gitlab::ErrorTracking).to receive(:track_exception).with(instance_of(Net::ReadTimeout),
          workflow_id: workflow.id)

        result = service.execute

        expect(result).to be_error
        expect(result.reason).to eq(:execute_workflow_failed)
      end
    end

    context 'when the connection fails mid-turn' do
      before do
        allow(Gitlab::HTTP).to receive(:post).and_yield(fragment(%({"a":1}\n))).and_raise(Net::ReadTimeout)
        allow(::Gitlab::ErrorTracking).to receive(:track_exception)
      end

      it 'falls back to the workflow status, which owns the outcome' do
        workflow.require_input!

        expect(service.execute).to be_success
      end

      it 'reports a turn that never reached a pause as failed', :aggregate_failures do
        result = service.execute

        expect(result).to be_error
        expect(result.reason).to eq(:flow_failed)
      end
    end
  end
end
