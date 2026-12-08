# frozen_string_literal: true

require 'spec_helper'

# rubocop:disable Style/StringConcatenation -- To distinguish new line as the delimiter and new line as tokens
RSpec.describe Gitlab::Duo::Chat::StepExecutor, feature_category: :chat_engine do
  let(:user) { create(:user) }
  let(:agent) { described_class.new(user, feature_setting) }
  let(:self_hosted_url) { nil }
  let(:cloud_connector_url) { 'https://staging.cloud.gitlab.com' }

  shared_examples_for '#step' do
    let(:params) do
      {
        prompt: "Hello",
        options: { chat_history: "" }
      }
    end

    let(:response) { instance_double(HTTParty::Response, headers: {}) }
    let(:expected_http_options) do
      hash_including(headers: {}, body: anything, timeout: Gitlab::AiGateway.timeout, allow_local_requests: true,
        stream_body: true)
    end

    before do
      allow(response).to receive_messages(success?: true, code: 200)
      allow(Gitlab::AiGateway).to receive_messages(
        self_hosted_url: self_hosted_url,
        cloud_connector_url: cloud_connector_url,
        headers: {}
      )
    end

    context 'when logging a model API key #security' do
      let(:output) { StringIO.new }
      let(:logger) { Gitlab::Llm::Logger.new(output) }
      let(:params) { super().merge(model_metadata: { api_key: 'test-api-key', name: 'test-model' }) }

      before do
        stub_application_setting(enabled_instance_verbose_ai_logs: true)
        stub_feature_flags(expanded_ai_logging: false)
        allow(Gitlab::Llm::Logger).to receive(:build).and_return(logger)
        allow(Gitlab::HTTP).to receive(:post).with(expected_url, expected_http_options).and_yield(
          '{"type":"final_answer_delta","data":{"text":"Hi","finish_reason":"stop"}}' \
            + described_class::EVENT_DELIMITER
        ).and_return(response)
      end

      it 'filters the log while preserving the outgoing request', :aggregate_failures do
        original_params = params.deep_dup

        agent.step(params)

        expect(Gitlab::HTTP).to have_received(:post).with(
          expected_url, hash_including(body: Gitlab::Json.dump(original_params)))
        entry = output.string.lines.map { |line| Gitlab::Json::SafeParser.parse(line) }
          .find { |record| record['ai_event_name'] == 'performing_request' }
        expect(entry.dig('params', 'model_metadata')).to eq('api_key' => '[FILTERED]', 'name' => 'test-model')
        expect(params).to eq(original_params)
        expect(output.string).not_to include('test-api-key')
      end
    end

    context 'when final answer delta events' do
      before do
        allow(Gitlab::HTTP).to receive(:post).with(
          expected_url,
          expected_http_options
        ).and_yield(
          '{"type": "final_answer_delta", "data": {"text": "Hi"}}' + described_class::EVENT_DELIMITER
        ).and_yield(
          '{"type": "final_answer_delta", "data": {"text": "I am good", "finish_reason": "stop"}}' \
            + described_class::EVENT_DELIMITER
        ).and_return(response)
      end

      it 'streams events' do
        events = agent.step(params)

        expect(events.count).to eq(2)
        expect(events.first).to be_instance_of(Gitlab::Duo::Chat::AgentEvents::FinalAnswerDelta)
        expect(events.first.text).to eq('Hi')
        expect(events.last).to be_instance_of(Gitlab::Duo::Chat::AgentEvents::FinalAnswerDelta)
        expect(events.last.text).to eq('I am good')
      end
    end

    context 'when tool action event' do
      before do
        allow(Gitlab::HTTP).to receive(:post).with(
          expected_url,
          expected_http_options
        ).and_yield(
          '{"type": "action", "data": {"thought": "I think I need to use issue_reader", ' \
            '"tool": "issue_reader", "tool_input": "#123"}}' + described_class::EVENT_DELIMITER
        ).and_return(response)
      end

      it 'streams events' do
        events = agent.step(params)

        expect(events.count).to eq(1)
        expect(events.first).to be_instance_of(Gitlab::Duo::Chat::AgentEvents::Action)
        expect(events.first.thought).to eq('I think I need to use issue_reader')
        expect(events.first.tool).to eq('issue_reader')
        expect(events.first.tool_input).to eq('#123')
      end

      it 'step multiple times' do
        agent.step(params)

        expect(agent.agent_steps).to eq([
          {
            action:
              { thought: 'I think I need to use issue_reader',
                tool: 'issue_reader',
                tool_input: '#123' }
          }
        ])

        agent.update_observation('Issue #123 is about deep learning models.')

        expect(agent.agent_steps).to eq([
          {
            action:
              { thought: 'I think I need to use issue_reader',
                tool: 'issue_reader',
                tool_input: '#123' },
            observation: 'Issue #123 is about deep learning models.'
          }
        ])

        agent.step(params)
      end
    end

    context 'when unknown event' do
      before do
        allow(Gitlab::HTTP).to receive(:post).with(
          expected_url,
          expected_http_options
        ).and_yield(
          '{"type": "unknown", "data": {"text": "indeterministic response"}}' + described_class::EVENT_DELIMITER
        ).and_return(response)
      end

      it 'streams events' do
        events = agent.step(params)

        expect(events.count).to eq(1)
        expect(events.first).to be_instance_of(Gitlab::Duo::Chat::AgentEvents::Unknown)
        expect(events.first.text).to eq('indeterministic response')
      end
    end

    context 'when data size of unknown event exceeds buffer size of Gitlab::HTTP' do
      before do
        allow(Gitlab::HTTP).to receive(:post).with(
          expected_url,
          expected_http_options
        ).and_yield(
          '{"type": "unknown",'
        ).and_yield(
          '"data": {"text": "indeterministic response"}}' + described_class::EVENT_DELIMITER
        ).and_return(response)
      end

      it 'streams events' do
        events = agent.step(params)

        expect(events.count).to eq(1)
        expect(events.first).to be_instance_of(Gitlab::Duo::Chat::AgentEvents::Unknown)
        expect(events.first.text).to eq('indeterministic response')
      end
    end

    context 'when multiple events exist in a single chunk' do
      before do
        allow(Gitlab::HTTP).to receive(:post).with(
          expected_url,
          expected_http_options
        ).and_yield(
          <<~CHUNK
            {"type": "final_answer_delta", "data": {"text": "Hi"}}
            {"type": "final_answer_delta", "data": {"text": "I am good", "finish_reason": "stop"}}

          CHUNK
        ).and_return(response)
      end

      it 'streams events' do
        events = agent.step(params)

        expect(events.count).to eq(2)
        expect(events.first).to be_instance_of(Gitlab::Duo::Chat::AgentEvents::FinalAnswerDelta)
        expect(events.first.text).to eq('Hi')
        expect(events.last).to be_instance_of(Gitlab::Duo::Chat::AgentEvents::FinalAnswerDelta)
        expect(events.last.text).to eq('I am good')
      end
    end

    context 'when multiple events are spread in multiple chunks' do
      before do
        allow(Gitlab::HTTP).to receive(:post).with(
          expected_url,
          expected_http_options
        ).and_yield(
          '{"type": "final_answer_delta", "data": {"text": "Hi"}}' + described_class::EVENT_DELIMITER +
            '{"type": "final_answer_delta"'
        ).and_yield(
          ', "data": {"text": "I am good", "finish_reason": "stop"}}' + described_class::EVENT_DELIMITER
        ).and_return(response)
      end

      it 'streams events' do
        events = agent.step(params)

        expect(events.count).to eq(2)
        expect(events.first).to be_instance_of(Gitlab::Duo::Chat::AgentEvents::FinalAnswerDelta)
        expect(events.first.text).to eq('Hi')
        expect(events.last).to be_instance_of(Gitlab::Duo::Chat::AgentEvents::FinalAnswerDelta)
        expect(events.last.text).to eq('I am good')
      end
    end

    context 'when new lines included in final answer delta data' do
      before do
        allow(Gitlab::HTTP).to receive(:post).with(
          expected_url,
          expected_http_options
        ).and_yield(
          '{"type": "final_answer_delta", "data": {"text": "\n\n```toml", "finish_reason": "stop"}}' \
            + described_class::EVENT_DELIMITER
        ).and_return(response)
      end

      it 'streams events' do
        events = agent.step(params)

        expect(events.count).to eq(1)
        expect(events.first).to be_instance_of(Gitlab::Duo::Chat::AgentEvents::FinalAnswerDelta)
        expect(events.first.text).to eq("\n\n```toml")
      end
    end

    context 'when got forbidden response' do
      before do
        allow(response).to receive_messages(success?: false, forbidden?: true)
        allow(Gitlab::HTTP).to receive(:post).with(
          expected_url,
          expected_http_options
        ).and_return(response)
      end

      it 'raises error' do
        expect { agent.step(params) }.to raise_error(Gitlab::AiGateway::ForbiddenError)
      end
    end

    context 'when got 4xx response' do
      before do
        allow(response).to receive_messages(success?: false, forbidden?: false, code: 400)
        allow(Gitlab::HTTP).to receive(:post).with(
          expected_url,
          expected_http_options
        ).and_return(response)
      end

      it 'raises error' do
        expect { agent.step(params) }.to raise_error(an_instance_of(Gitlab::AiGateway::ClientError))
      end
    end

    context 'when got 413 response' do
      before do
        allow(response).to receive_messages(success?: false, forbidden?: false, code: 413)
        allow(Gitlab::HTTP).to receive(:post).with(
          expected_url,
          expected_http_options
        ).and_return(response)
      end

      it 'raises a request too large error' do
        expect { agent.step(params) }.to raise_error(Gitlab::AiGateway::RequestTooLargeError)
      end
    end

    context 'when got 5xx response' do
      before do
        allow(response).to receive_messages(success?: false, forbidden?: false, code: 500)
        allow(Gitlab::HTTP).to receive(:post).with(
          expected_url,
          expected_http_options
        ).and_return(response)
      end

      it 'raises error' do
        expect { agent.step(params) }.to raise_error(Gitlab::AiGateway::ServerError)
      end
    end

    context 'when the other error case' do
      before do
        allow(response).to receive_messages(success?: false, forbidden?: false, code: 0)
        allow(Gitlab::HTTP).to receive(:post).with(
          expected_url,
          expected_http_options
        ).and_return(response)
      end

      it 'raises error' do
        expect { agent.step(params) }.to raise_error(described_class::ConnectionError)
      end
    end

    context 'when governing_namespace is set' do
      let_it_be(:group) { create(:group) }

      before do
        allow_next_instance_of(::Ai::UserAuthorizer) do |authorizer|
          allow(authorizer).to receive(:governing_namespace).and_return(group)
        end
        allow(Gitlab::HTTP).to receive(:post).with(expected_url, anything)
          .and_yield('{"type": "final_answer_delta", "data": {"text": "Hi"}}' + described_class::EVENT_DELIMITER)
          .and_return(response)
      end

      it 'passes the organization_id and governing_namespace_id to headers' do
        expect(Gitlab::AiGateway).to receive(:headers).with(
          hash_including(organization_id: group.organization_id, governing_namespace_id: group.id)
        ).and_return({})

        agent.step(params)
      end
    end

    context 'when governing_namespace is not set' do
      before do
        allow_next_instance_of(::Ai::UserAuthorizer) do |authorizer|
          allow(authorizer).to receive(:governing_namespace).and_return(nil)
        end
        allow(Gitlab::HTTP).to receive(:post).with(expected_url, anything)
          .and_yield('{"type": "final_answer_delta", "data": {"text": "Hi"}}' + described_class::EVENT_DELIMITER)
          .and_return(response)
      end

      it 'passes nil organization_id and governing_namespace_id to headers' do
        expect(Gitlab::AiGateway).to receive(:headers).with(
          hash_including(organization_id: nil, governing_namespace_id: nil)
        ).and_return({})

        agent.step(params)
      end
    end

    context 'when namespace_id, project_id, and governing_namespace_id are provided' do
      let(:agent) do
        described_class.new(user, feature_setting, namespace_id: 10, project_id: 20, governing_namespace_id: 30)
      end

      before do
        allow(Gitlab::HTTP).to receive(:post).with(expected_url, anything)
          .and_yield('{"type": "final_answer_delta", "data": {"text": "Hi"}}' + described_class::EVENT_DELIMITER)
          .and_return(response)
      end

      it 'forwards them to Gitlab::AiGateway.headers' do
        expect(Gitlab::AiGateway).to receive(:headers).with(
          hash_including(namespace_id: 10, project_id: 20, governing_namespace_id: 30)
        ).and_return({})

        agent.step(params)
      end
    end
  end

  describe '#step' do
    context 'when is_duo_code_review is false (default)' do
      let(:agent) { described_class.new(user, nil) }

      it 'uses duo_classic_chat unit primitive' do
        expect(Gitlab::AiGateway).to receive(:headers).with(
          hash_including(unit_primitive_name: :duo_classic_chat)
        ).and_return({})

        allow(Gitlab::HTTP).to receive(:post).and_return(
          instance_double(HTTParty::Response, headers: {}, success?: true, code: 200)
        )

        agent.step({})
      end
    end

    context 'when is_duo_code_review is true' do
      let(:agent) { described_class.new(user, nil, is_duo_code_review: true) }

      it 'uses duo_chat unit primitive' do
        expect(Gitlab::AiGateway).to receive(:headers).with(
          hash_including(unit_primitive_name: :duo_chat)
        ).and_return({})

        allow(Gitlab::HTTP).to receive(:post).and_return(
          instance_double(HTTParty::Response, headers: {}, success?: true, code: 200)
        )

        agent.step({})
      end
    end

    context 'when a feature setting is given' do
      let(:feature_setting) { create(:ai_feature_setting, feature: :duo_chat) }
      let(:agent) { described_class.new(user, feature_setting, is_duo_code_review: true) }

      # Without this the token is issued from the duo_chat unit primitive's own feature setting, which
      # self-hosted instances without an Agent Platform add-on cannot configure, leaving them unauthenticated.
      it 'forwards it to Gitlab::AiGateway.headers so the token is signed from the same setting as the body' do
        expect(Gitlab::AiGateway).to receive(:headers).with(
          hash_including(unit_primitive_name: :duo_chat, feature_setting: feature_setting)
        ).and_return({})

        allow(Gitlab::HTTP).to receive(:post).and_return(
          instance_double(HTTParty::Response, headers: {}, success?: true, code: 200)
        )

        agent.step({})
      end
    end

    context 'when there is no feature setting' do
      context 'when self-hosted AI Gateway url is set up' do
        it_behaves_like '#step' do
          let(:feature_setting) { nil }
          let(:self_hosted_url) { 'http://local-aigw:5052' }
          let(:expected_url) { "#{self_hosted_url}/v2/chat/agent" }
        end
      end

      context 'when self-hosted AI Gateway url is not set up' do
        it_behaves_like '#step' do
          let(:feature_setting) { nil }
          let(:expected_url) { "#{cloud_connector_url}/v2/chat/agent" }
        end
      end
    end

    context 'when duo is self-hosted' do
      it_behaves_like '#step' do
        let(:feature_setting) { create(:ai_feature_setting, feature: :duo_chat) }
        let(:self_hosted_url) { 'http://local-aigw:5052' }
        let(:expected_url) { "#{self_hosted_url}/v2/chat/agent" }
      end
    end

    context 'when duo is vendored' do
      it_behaves_like '#step' do
        let(:feature_setting) { create(:ai_feature_setting, feature: :duo_chat, provider: :vendored) }
        let(:self_hosted_url) { 'http://local-aigw:5052' }
        let(:expected_url) { "#{cloud_connector_url}/v2/chat/agent" }
      end
    end

    context 'when the cloud connector access token is in question' do
      let(:feature_setting) { nil }
      let(:params) { { prompt: "Hello", options: { chat_history: "" } } }
      let(:reason) do
        'An offline cloud license is not issued a cloud connector access token, so this request would ' \
          'reach the cloud connector without one.'
      end

      before do
        allow(Gitlab::AiGateway).to receive_messages(
          self_hosted_url: self_hosted_url,
          cloud_connector_url: cloud_connector_url,
          headers: {}
        )
      end

      shared_examples 'requesting the AI Gateway' do
        it 'requests the AI Gateway' do
          expect(Gitlab::HTTP).to receive(:post).with("#{expected_base_url}/v2/chat/agent", anything)
            .and_return(instance_double(HTTParty::Response, headers: {}, success?: true, code: 200))

          agent.step(params)
        end
      end

      context 'when the instance is on an offline cloud license' do
        let(:logger) { instance_double(Gitlab::Llm::Logger, conditional_info: nil, info: nil) }

        before do
          create_current_license(cloud_licensing_enabled: true, offline_cloud_licensing_enabled: true)
          allow(Gitlab::Llm::Logger).to receive(:build).and_return(logger)
        end

        it 'raises a connection error naming the URL and does not request the AI Gateway' do
          expect(Gitlab::HTTP).not_to receive(:post)
          expect(logger).not_to receive(:conditional_info)
            .with(user, hash_including(message: 'Request to v2/chat/agent'))

          expect { agent.step(params) }.to raise_error(
            Gitlab::AiGateway::NoCloudConnectorTokenError,
            "#{reason} Set the \"Local AI Gateway URL\" in your GitLab Duo settings"
          )
        end

        context 'and the AI Gateway URL is set' do
          let(:self_hosted_url) { 'http://local-aigw:5052' }

          it_behaves_like 'requesting the AI Gateway' do
            let(:feature_setting) { create(:ai_feature_setting, feature: :duo_chat) }
            let(:expected_base_url) { self_hosted_url }
          end

          context 'and duo chat is vendored' do
            let(:feature_setting) { create(:ai_feature_setting, feature: :duo_chat, provider: :vendored) }

            it 'raises a connection error naming the model assignment and does not request the AI Gateway' do
              expect(Gitlab::HTTP).not_to receive(:post)
              expect(logger).not_to receive(:conditional_info)
                .with(user, hash_including(message: 'Request to v2/chat/agent'))

              expect { agent.step(params) }.to raise_error(
                Gitlab::AiGateway::NoCloudConnectorTokenError,
                "#{reason} Assign a self-hosted model to the \"General Chat\" feature settings in your " \
                  "GitLab Duo settings"
              )
            end
          end

          context 'and the feature setting is the one Chat selects' do
            let(:feature_setting) { Ai::FeatureSettingSelectionService.new(user, :duo_chat, nil).execute.payload }

            shared_examples 'refusing naming the model assignment' do
              it 'raises a connection error naming the model assignment and does not request the AI Gateway' do
                expect(feature_setting).to be_nil
                expect(Gitlab::HTTP).not_to receive(:post)

                expect { agent.step(params) }.to raise_error(
                  Gitlab::AiGateway::NoCloudConnectorTokenError,
                  'An offline cloud license is not issued a cloud connector access token, so the Local AI Gateway ' \
                    'would reject this request. Assign a self-hosted model to the "General Chat" feature settings ' \
                    'in your GitLab Duo settings'
                )
              end
            end

            context 'and duo chat is GitLab-managed' do
              before do
                create(:ai_feature_setting, feature: :duo_chat, provider: :vendored)
              end

              it_behaves_like 'refusing naming the model assignment'
            end

            context 'and duo chat has no feature setting' do
              it_behaves_like 'refusing naming the model assignment'
            end

            context 'and duo chat is self-hosted' do
              let!(:chat_setting) { create(:ai_feature_setting, feature: :duo_chat) }

              it_behaves_like 'requesting the AI Gateway' do
                let(:expected_base_url) { self_hosted_url }
              end

              it 'selects the self-hosted feature setting' do
                expect(feature_setting).to eq(chat_setting)
              end
            end
          end

          context 'and the request is for Duo Code Review' do
            let(:agent) { described_class.new(user, feature_setting, is_duo_code_review: true) }

            shared_examples 'refusing naming the Agentic Chat model assignment' do
              it 'raises a connection error naming the model assignment and does not request the AI Gateway' do
                expect(Gitlab::HTTP).not_to receive(:post)

                expect { agent.step(params) }.to raise_error(
                  Gitlab::AiGateway::NoCloudConnectorTokenError,
                  'An offline cloud license is not issued a cloud connector access token, so the Local AI Gateway ' \
                    'would reject this request. Assign a self-hosted model to the "Agentic Chat" feature settings ' \
                    'in your GitLab Duo settings'
                )
              end
            end

            it_behaves_like 'refusing naming the Agentic Chat model assignment'

            context 'and only general chat is self-hosted' do
              before do
                create(:ai_feature_setting, feature: :duo_chat)
              end

              it_behaves_like 'refusing naming the Agentic Chat model assignment'
            end

            context 'and agentic chat is self-hosted' do
              before do
                create(:ai_feature_setting, feature: :duo_agent_platform_agentic_chat)
              end

              it_behaves_like 'requesting the AI Gateway' do
                let(:expected_base_url) { self_hosted_url }
              end
            end
          end
        end
      end

      context 'when the instance is on an online cloud license' do
        before do
          create_current_license(cloud_licensing_enabled: true)
        end

        it_behaves_like 'requesting the AI Gateway' do
          let(:expected_base_url) { cloud_connector_url }
        end
      end

      context 'when the instance has no license' do
        before do
          allow(License).to receive(:current).and_return(nil)
        end

        it_behaves_like 'requesting the AI Gateway' do
          let(:expected_base_url) { cloud_connector_url }
        end
      end
    end

    describe 'cut-off warning' do
      let(:feature_setting) { nil }
      let(:agent) { described_class.new(user, feature_setting) }
      let(:params) { { prompt: "Hello", options: { chat_history: "" } } }
      let(:response) { instance_double(HTTParty::Response, headers: {}, success?: true, code: 200) }
      let(:finish_reason) { nil }
      let(:event_data) { { "text" => "Hi", "finish_reason" => finish_reason }.compact }
      let(:event_json) do
        { "type" => "final_answer_delta", "data" => event_data }.to_json + described_class::EVENT_DELIMITER
      end

      before do
        allow(Gitlab::AiGateway).to receive_messages(
          self_hosted_url: nil, cloud_connector_url: cloud_connector_url, headers: {}
        )
        allow(Gitlab::HTTP).to receive(:post).and_yield(event_json).and_return(response)
      end

      shared_examples 'does not append the cut-off warning' do
        it 'does not append the cut-off warning event' do
          events = agent.step(params)

          expect(events.last.try(:text)).not_to eq(described_class::CUT_OFF_WARNING)
        end
      end

      context 'when the last final answer delta has no finish_reason' do
        it 'appends the network cut-off warning event to the events array' do
          events = agent.step(params)

          expect(events.last).to be_instance_of(Gitlab::Duo::Chat::AgentEvents::FinalAnswerDelta)
          expect(events.last.text).to eq(described_class::CUT_OFF_WARNING)
        end

        it 'yields the cut-off warning event to the block' do
          yielded = []
          agent.step(params) { |event| yielded << event }

          expect(yielded.last).to be_instance_of(Gitlab::Duo::Chat::AgentEvents::FinalAnswerDelta)
          expect(yielded.last.text).to eq(described_class::CUT_OFF_WARNING)
        end

        it 'logs an error' do
          expect(agent).to receive(:log_error).with(
            hash_including(message: "Final answer streaming wasn't completed.")
          )

          agent.step(params)
        end
      end

      context "when the last final answer delta has finish_reason 'stop'" do
        let(:finish_reason) { 'stop' }

        it_behaves_like 'does not append the cut-off warning'
      end

      described_class::MAX_TOKENS_FINISH_REASONS.each do |reason|
        context "when the last final answer delta has finish_reason '#{reason}'" do
          let(:finish_reason) { reason }

          it 'appends the max-tokens warning event to the events array' do
            events = agent.step(params)

            expect(events.last).to be_instance_of(Gitlab::Duo::Chat::AgentEvents::FinalAnswerDelta)
            expect(events.last.text).to eq(described_class::MAX_TOKENS_WARNING)
          end

          it 'yields the max-tokens warning event to the block' do
            yielded = []
            agent.step(params) { |event| yielded << event }

            expect(yielded.last).to be_instance_of(Gitlab::Duo::Chat::AgentEvents::FinalAnswerDelta)
            expect(yielded.last.text).to eq(described_class::MAX_TOKENS_WARNING)
          end

          it 'logs an error' do
            expect(agent).to receive(:log_error).with(
              hash_including(message: "Final answer streaming wasn't completed.")
            )

            agent.step(params)
          end
        end
      end

      context 'when a usage event trails the final answer delta' do
        let(:usage_json) do
          { "type" => "usage",
            "data" => { "usage" => { "claude-sonnet-4-5" => { "input_tokens" => 8, "output_tokens" => 12 } } } }
            .to_json + described_class::EVENT_DELIMITER
        end

        let(:event_json) do
          { "type" => "final_answer_delta", "data" => event_data }.to_json +
            described_class::EVENT_DELIMITER + usage_json
        end

        it 'still appends the cut-off warning event' do
          events = agent.step(params)

          expect(events.last).to be_instance_of(Gitlab::Duo::Chat::AgentEvents::FinalAnswerDelta)
          expect(events.last.text).to eq(described_class::CUT_OFF_WARNING)
        end

        it 'keeps the usage event in the events array' do
          expect(agent.step(params)).to include(
            an_object_having_attributes(
              class: Gitlab::Duo::Chat::AgentEvents::Usage,
              usage: { "claude-sonnet-4-5" => { "input_tokens" => 8, "output_tokens" => 12 } }
            )
          )
        end

        context "when the final answer delta has finish_reason 'stop'" do
          let(:finish_reason) { 'stop' }

          it_behaves_like 'does not append the cut-off warning'
        end
      end

      context 'when the only event is a usage event' do
        let(:event_json) do
          { "type" => "usage", "data" => { "usage" => {} } }.to_json + described_class::EVENT_DELIMITER
        end

        it_behaves_like 'does not append the cut-off warning'
      end

      context 'when the last event is a tool action' do
        let(:event_json) do
          '{"type": "action", "data": {"thought": "x", "tool": "issue_reader", "tool_input": "#123"}}' \
            + described_class::EVENT_DELIMITER
        end

        it_behaves_like 'does not append the cut-off warning'
      end

      context 'when the last event is an unknown event' do
        let(:event_json) do
          '{"type": "unknown", "data": {"text": "indeterministic response"}}' + described_class::EVENT_DELIMITER
        end

        it_behaves_like 'does not append the cut-off warning'
      end

      context 'when no events are received' do
        let(:event_json) { '' }

        it_behaves_like 'does not append the cut-off warning'
      end
    end
  end
end
# rubocop:enable Style/StringConcatenation
