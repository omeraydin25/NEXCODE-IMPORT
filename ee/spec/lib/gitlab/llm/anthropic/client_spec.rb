# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Llm::Anthropic::Client, feature_category: :ai_abstraction_layer do
  it_behaves_like 'anthropic client' do
    let(:unit_primitive) { :explain_vulnerability }
  end

  context 'when the instance is on an offline cloud license and no AI Gateway URL is set' do
    let_it_be(:user) { create(:user) }
    let(:logger) { instance_double(Gitlab::Llm::Logger, conditional_info: nil, info: nil) }
    let(:message) do
      'An offline cloud license is not issued a cloud connector access token, so this request would ' \
        'reach the cloud connector without one. Set the "Local AI Gateway URL" in your GitLab Duo settings'
    end

    subject(:client) { described_class.new(user, unit_primitive: :explain_vulnerability) }

    before do
      create_current_license(cloud_licensing_enabled: true, offline_cloud_licensing_enabled: true)
      stub_application_setting(ai_gateway_url: nil)
      allow(Gitlab::Llm::Logger).to receive(:build).and_return(logger)
    end

    it 'raises naming the URL and does not request the Anthropic proxy', :aggregate_failures do
      expect(Gitlab::HTTP).not_to receive(:post)

      expect { client.complete(prompt: 'anything') }
        .to raise_error(Gitlab::AiGateway::NoCloudConnectorTokenError, message)
      expect { client.stream(prompt: 'anything') }
        .to raise_error(Gitlab::AiGateway::NoCloudConnectorTokenError, message)
    end
  end

  context 'when the instance is on an offline cloud license and the AI Gateway URL is set' do
    let_it_be(:user) { create(:user) }
    let(:logger) { instance_double(Gitlab::Llm::Logger, conditional_info: nil, info: nil) }

    subject(:client) { described_class.new(user, unit_primitive: :explain_vulnerability) }

    before do
      create_current_license(cloud_licensing_enabled: true, offline_cloud_licensing_enabled: true)
      stub_application_setting(ai_gateway_url: 'http://local-aigw:5052')
      allow(Gitlab::Llm::Logger).to receive(:build).and_return(logger)
    end

    it 'raises naming the model assignment and does not request the Anthropic proxy' do
      expect(Gitlab::HTTP).not_to receive(:post)

      expect { client.complete(prompt: 'anything') }.to raise_error(
        Gitlab::AiGateway::NoCloudConnectorTokenError,
        'An offline cloud license is not issued a cloud connector access token, so the Local AI Gateway would ' \
          'reject this request. Assign a self-hosted model to the "Vulnerability Explanation" feature settings ' \
          'in your GitLab Duo settings'
      )
    end

    context 'and the feature of the unit primitive is self-hosted' do
      before do
        create(:ai_feature_setting, feature: :duo_chat_explain_vulnerability)
        allow(Gitlab::AiGateway).to receive(:headers).and_return({})
      end

      it 'requests the Anthropic proxy of the AI Gateway' do
        expect(Gitlab::HTTP).to receive(:post)
          .with('http://local-aigw:5052/v1/proxy/anthropic/v1/complete', anything)
          .and_return(nil)

        expect(client.complete(prompt: 'anything')).to be_nil
      end
    end
  end
end
