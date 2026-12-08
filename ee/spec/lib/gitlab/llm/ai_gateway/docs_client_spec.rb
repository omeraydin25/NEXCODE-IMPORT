# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Llm::AiGateway::DocsClient, feature_category: :ai_abstraction_layer do
  include StubRequests

  let_it_be(:group) { create(:group) }
  let_it_be(:user) { create(:user) }

  let(:options) { {} }
  let(:expected_request_body) { default_body_params }

  let(:enabled_by_namespace_ids) { [1, 2] }
  let(:enablement_type) { 'add_on' }
  let(:auth_response) do
    instance_double(Ai::UserAuthorizable::Response,
      namespace_ids: enabled_by_namespace_ids, enablement_type: enablement_type)
  end

  let(:expected_request_headers) { { 'header' => 'value' } }

  let(:default_body_params) do
    {
      type: described_class::DEFAULT_TYPE,
      metadata: {
        source: described_class::DEFAULT_SOURCE,
        version: Gitlab.version_info.to_s
      },
      payload: {
        query: "anything"
      }
    }
  end

  let(:expected_response) do
    { "foo" => "bar" }
  end

  let(:self_hosted_url) { 'http://local-aigw:5052' }
  let(:cloud_connector_url) { 'https://staging.cloud.gitlab.com' }
  let(:request_url) { "#{self_hosted_url}/v1/search/gitlab-docs" }
  let(:tracking_context) { { request_id: 'uuid', action: 'chat' } }
  let(:response_body) { expected_response.to_json }
  let(:http_status) { 200 }
  let(:response_headers) { { 'Content-Type' => 'application/json' } }

  before do
    allow(user).to receive_messages(allowed_to_use: auth_response)
    allow_next_instance_of(::Ai::UserAuthorizer) do |authorizer|
      allow(authorizer).to receive(:governing_namespace).and_return(group)
    end
    allow(Gitlab::AiGateway).to receive(:headers)
      .with(user: user, unit_primitive_name: :duo_classic_chat, ai_feature_name: :chat,
        organization_id: ::Ai::UserAuthorizer.for(user).governing_namespace&.organization_id,
        namespace_id: nil, project_id: nil,
        governing_namespace_id: ::Ai::UserAuthorizer.for(user).governing_namespace&.id)
      .and_return(expected_request_headers)
    allow(Gitlab::AiGateway).to receive_messages(
      self_hosted_url: self_hosted_url,
      cloud_connector_url: cloud_connector_url
    )
  end

  describe '#search', :with_cloud_connector do
    before do
      stub_request(:post, request_url)
        .with(
          body: expected_request_body.to_json,
          headers: expected_request_headers
        )
        .to_return(
          status: http_status,
          body: response_body,
          headers: response_headers
        )
    end

    subject(:result) do
      described_class.new(user, tracking_context: tracking_context).search(query: 'anything', **options)
    end

    it 'returns response', quarantine: 'https://gitlab.com/gitlab-org/gitlab/-/issues/463071' do
      expect(Gitlab::HTTP).to receive(:post).with(
        anything,
        hash_including(timeout: Gitlab::AiGateway.timeout)
      ).and_call_original
      expect(result.parsed_response).to eq(expected_response)
    end

    context 'when duo chat is self-hosted' do
      let_it_be(:feature_setting) { create(:ai_feature_setting, feature: :duo_chat) }

      it 'returns response for duo_chat' do
        expect(Gitlab::HTTP).to receive(:post).with(
          anything,
          hash_including(timeout: Gitlab::AiGateway.timeout)
        ).and_call_original
        expect(result.parsed_response).to eq(expected_response)
      end
    end

    context 'when duo chat is vendored' do
      let(:request_url) { "#{cloud_connector_url}/v1/search/gitlab-docs" }
      let_it_be(:feature_setting) { create(:ai_feature_setting, feature: :duo_chat, provider: :vendored) }

      it 'returns response for vendored duo_chat' do
        expect(Gitlab::HTTP).to receive(:post).with(
          anything,
          hash_including(timeout: Gitlab::AiGateway.timeout)
        ).and_call_original
        expect(result.parsed_response).to eq(expected_response)
      end
    end

    context 'when governing_namespace is nil' do
      before do
        allow_next_instance_of(::Ai::UserAuthorizer) do |authorizer|
          allow(authorizer).to receive(:governing_namespace).and_return(nil)
        end
        allow(Gitlab::AiGateway).to receive(:headers)
          .with(user: user, unit_primitive_name: :duo_classic_chat, ai_feature_name: :chat,
            organization_id: nil, namespace_id: nil, project_id: nil, governing_namespace_id: nil)
          .and_return(expected_request_headers)
      end

      it 'passes nil organization_id' do
        expect(result.parsed_response).to eq(expected_response)
      end
    end

    context 'when namespace_id, project_id, and governing_namespace_id are provided' do
      subject(:result) do
        described_class.new(
          user,
          tracking_context: tracking_context,
          namespace_id: 10,
          project_id: 20,
          governing_namespace_id: 30
        ).search(query: 'anything', **options)
      end

      before do
        allow(Gitlab::AiGateway).to receive(:headers)
          .with(hash_including(namespace_id: 10, project_id: 20, governing_namespace_id: 30))
          .and_return(expected_request_headers)
      end

      it 'forwards them to Gitlab::AiGateway.headers' do
        result
        expect(Gitlab::AiGateway).to have_received(:headers).with(hash_including(namespace_id: 10, project_id: 20,
          governing_namespace_id: 30))
      end
    end

    context 'when the cloud connector access token is in question' do
      let(:logger) { instance_double(Gitlab::Llm::Logger, info: nil, conditional_info: nil) }
      let(:reason) do
        'An offline cloud license is not issued a cloud connector access token, so this request would ' \
          'reach the cloud connector without one.'
      end

      before do
        allow(Gitlab::Llm::Logger).to receive(:build).and_return(logger)
      end

      shared_examples 'refusing the search' do
        it 'returns nothing, logs the setting to change and does not request the AI Gateway', :aggregate_failures do
          expect(Gitlab::HTTP).not_to receive(:post)
          expect(logger).to receive(:error).with(hash_including(message: "#{reason} #{action}"))

          expect(result).to be_nil
        end
      end

      shared_examples 'searching the docs' do
        it 'requests the AI Gateway' do
          expect(Gitlab::HTTP).to receive(:post).and_call_original

          expect(result.parsed_response).to eq(expected_response)
        end
      end

      context 'when the instance is on an offline cloud license' do
        before do
          create_current_license(cloud_licensing_enabled: true, offline_cloud_licensing_enabled: true)
        end

        it_behaves_like 'refusing the search' do
          let(:reason) do
            'An offline cloud license is not issued a cloud connector access token, so the Local AI Gateway ' \
              'would reject this request.'
          end

          let(:action) do
            'Assign a self-hosted model to the "General Chat" feature settings in your GitLab Duo settings'
          end
        end

        context 'and duo chat is self-hosted' do
          before do
            create(:ai_feature_setting, feature: :duo_chat)
          end

          it_behaves_like 'searching the docs'
        end

        context 'and no AI Gateway URL is set' do
          let(:self_hosted_url) { nil }
          let(:request_url) { "#{cloud_connector_url}/v1/search/gitlab-docs" }

          it_behaves_like 'refusing the search' do
            let(:action) { 'Set the "Local AI Gateway URL" in your GitLab Duo settings' }
          end
        end

        context 'and duo chat is vendored' do
          let(:request_url) { "#{cloud_connector_url}/v1/search/gitlab-docs" }

          before do
            create(:ai_feature_setting, feature: :duo_chat, provider: :vendored)
          end

          it_behaves_like 'refusing the search' do
            let(:action) do
              'Assign a self-hosted model to the "General Chat" feature settings in your GitLab Duo settings'
            end
          end
        end
      end

      context 'when no AI Gateway URL is set' do
        let(:self_hosted_url) { nil }
        let(:request_url) { "#{cloud_connector_url}/v1/search/gitlab-docs" }

        context 'and the instance is on an online cloud license' do
          before do
            create_current_license(cloud_licensing_enabled: true)
          end

          it_behaves_like 'searching the docs'
        end

        context 'and the instance has no license' do
          before do
            allow(License).to receive(:current).and_return(nil)
          end

          it_behaves_like 'searching the docs'
        end
      end
    end
  end
end
