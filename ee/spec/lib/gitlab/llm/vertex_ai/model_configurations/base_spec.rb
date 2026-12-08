# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Llm::VertexAi::ModelConfigurations::Base, feature_category: :ai_abstraction_layer do
  let_it_be(:user) { create(:user) }

  subject(:config) { described_class.new(user: user) }

  describe '#url' do
    before do
      stub_const("#{described_class}::NAME", 'awesome-model')
    end

    it 'returns url' do
      expect(config.url).to eq(
        "#{Gitlab::AiGateway.url}/v1/proxy/vertex-ai/v1/projects/PROJECT/locations/LOCATION" \
          "/publishers/google/models/awesome-model:predict"
      )
    end

    context 'when the instance is on an offline cloud license and no AI Gateway URL is set' do
      before do
        create_current_license(cloud_licensing_enabled: true, offline_cloud_licensing_enabled: true)
        stub_application_setting(ai_gateway_url: nil)
      end

      it 'raises naming the URL' do
        expect { config.url }.to raise_error(
          Gitlab::AiGateway::NoCloudConnectorTokenError,
          'An offline cloud license is not issued a cloud connector access token, so this request would ' \
            'reach the cloud connector without one. Set the "Local AI Gateway URL" in your GitLab Duo settings'
        )
      end
    end

    context 'when the instance is on an offline cloud license and the AI Gateway URL is set' do
      before do
        create_current_license(cloud_licensing_enabled: true, offline_cloud_licensing_enabled: true)
        stub_application_setting(ai_gateway_url: 'http://local-aigw:5052')
      end

      it 'raises naming the model assignment of the unit primitive' do
        expect { config.url(unit_primitive: :explain_vulnerability) }.to raise_error(
          Gitlab::AiGateway::NoCloudConnectorTokenError,
          'An offline cloud license is not issued a cloud connector access token, so the Local AI Gateway ' \
            'would reject this request. Assign a self-hosted model to the "Vulnerability Explanation" feature ' \
            'settings in your GitLab Duo settings'
        )
      end

      it 'resolves the AI Gateway proxy when the feature of the unit primitive is self-hosted' do
        create(:ai_feature_setting, feature: :duo_chat_explain_vulnerability)

        expect(config.url(unit_primitive: :explain_vulnerability))
          .to start_with('http://local-aigw:5052/v1/proxy/vertex-ai/v1/projects/')
      end
    end
  end
end
