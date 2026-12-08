# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Llm::AiGateway::ModelMetadata, feature_category: :ai_abstraction_layer do
  let_it_be(:organization) { create(:common_organization) }
  let_it_be(:self_hosted_model) { create(:ai_self_hosted_model) }
  let_it_be(:self_hosted_feature_setting) { create(:ai_feature_setting, self_hosted_model: self_hosted_model) }
  let(:feature_setting) { self_hosted_feature_setting }
  let(:model_metadata) { described_class.new(feature_setting: feature_setting) }

  before do
    stub_current_organization(organization)
  end

  describe '#to_params' do
    subject(:to_params) { model_metadata.to_params }

    context 'when feature_setting is self-hosted' do
      it 'returns self-hosted params' do
        is_expected.to eq({
          provider: :openai,
          name: self_hosted_model.model,
          endpoint: self_hosted_model.endpoint,
          api_key: self_hosted_model.api_token,
          identifier: self_hosted_model.identifier
        })
      end
    end

    context 'when the self-hosted model has an IAM role' do
      let(:self_hosted_model) do
        build_stubbed(:ai_self_hosted_model, provider: :bedrock, endpoint: nil, api_token: nil,
          identifier: 'bedrock/model', iam_role: 'arn:aws:iam::123456789012:role/my-role')
      end

      let(:feature_setting) do
        build_stubbed(:ai_feature_setting, feature: :duo_chat, self_hosted_model: self_hosted_model)
      end

      it 'includes the IAM role for chat' do
        is_expected.to include(iam_role: 'arn:aws:iam::123456789012:role/my-role')
      end
    end

    context 'when feature_setting is not self-hosted and Ai::AmazonQ is connected' do
      let(:feature_setting) { nil }

      before do
        allow(::Ai::AmazonQ).to receive(:connected?).and_return(true)
        ::Ai::Setting.for_organization(organization).update!(amazon_q_role_arn: "role-arn")
      end

      it 'returns amazon_q params' do
        is_expected.to eq({
          provider: :amazon_q,
          name: :amazon_q,
          role_arn: "role-arn"
        })
      end
    end

    context 'when feature_setting is not self-hosted and Ai::AmazonQ is not connected' do
      let(:feature_setting) { nil }

      before do
        allow(::Ai::AmazonQ).to receive(:connected?).and_return(false)
      end

      it { is_expected.to be_nil }
    end

    context 'when feature_setting is a NamespaceFeatureSetting' do
      let_it_be(:root_namespace) { create(:group) }

      let(:feature_name) { 'duo_chat' }
      let(:model_ref) { 'claude-3-7-sonnet-20250219' }

      let(:feature_setting) do
        create(
          :ai_namespace_feature_setting,
          namespace: root_namespace,
          feature: feature_name,
          offered_model_ref: model_ref
        )
      end

      it 'returns the correct namespace_settings_params' do
        is_expected.to eq({
          provider: 'gitlab',
          identifier: model_ref,
          feature_setting: 'duo_chat'
        })
      end
    end

    context 'with a model selection setting of a classic feature' do
      let(:user) { build_stubbed(:user) }
      let(:group) { build_stubbed(:group) }
      let(:model_metadata) { described_class.new(feature_setting: feature_setting, user: user) }
      let(:feature_setting) do
        build(:ai_namespace_feature_setting,
          namespace: group, feature: :review_merge_request, offered_model_ref: offered_model_ref)
      end

      let(:model_definitions_response) do
        ServiceResponse.success(payload: {
          'models' => [],
          'unit_primitives' => [
            {
              'feature_setting' => 'review_merge_request',
              'default_models' => ['claude_sonnet_4_5_20250929_bedrock'],
              'selectable_models' => %w[claude_sonnet_4_5_20250929_bedrock claude_sonnet_4_6],
              'beta_models' => ['claude_beta_model'],
              'dev' => { 'selectable_models' => ['claude_dev_model'] }
            }
          ]
        })
      end

      let(:offered_model_ref) { 'claude_sonnet_4_5_20250929' }

      before do
        allow(::Ai::ModelSelection::ModelDefinitions).to receive(:fetch).with(user)
          .and_return(::Ai::ModelSelection::ModelDefinitions.new(model_definitions_response))
      end

      context 'when AI Gateway lists the pinned model for the feature' do
        where(:offered_model_ref) do
          %w[claude_sonnet_4_5_20250929_bedrock claude_sonnet_4_6 claude_beta_model claude_dev_model]
        end

        with_them do
          it 'sends the pinned model' do
            is_expected.to include(identifier: offered_model_ref)
          end

          it 'does not log the setting' do
            expect(Gitlab::AppLogger).not_to receive(:info)

            to_params
          end
        end
      end

      context 'when AI Gateway no longer lists the pinned model for the feature' do
        it 'sends no identifier, so AI Gateway serves the feature default' do
          is_expected.to eq({ provider: 'gitlab', feature_setting: 'review_merge_request', identifier: nil })
        end

        it 'logs the setting with its pinned model, so it can be cleaned up' do
          expect(Gitlab::AppLogger).to receive(:info).with(
            message: 'Sending no model identifier for a pinned model that AI Gateway does not list',
            event: 'unlisted_pinned_model',
            feature: 'review_merge_request',
            pinned_model_ref: 'claude_sonnet_4_5_20250929',
            Labkit::Fields::GL_NAMESPACE_ID => group.id,
            ai_component: 'model_selection'
          )

          to_params
        end
      end

      context 'when the model definitions are not available' do
        let(:model_definitions_response) { ServiceResponse.error(message: 'Failed to fetch model definitions') }

        it 'sends the pinned model' do
          is_expected.to include(identifier: 'claude_sonnet_4_5_20250929')
        end
      end

      context 'when the model definitions do not have the feature' do
        let(:model_definitions_response) do
          ServiceResponse.success(payload: { 'models' => [], 'unit_primitives' => [] })
        end

        it 'sends the pinned model' do
          is_expected.to include(identifier: 'claude_sonnet_4_5_20250929')
        end
      end

      context 'without a user' do
        let(:model_metadata) { described_class.new(feature_setting: feature_setting) }

        it 'sends the pinned model without fetching the model definitions', :aggregate_failures do
          is_expected.to include(identifier: 'claude_sonnet_4_5_20250929')
          expect(::Ai::ModelSelection::ModelDefinitions).not_to have_received(:fetch)
        end
      end

      context 'when the setting uses the GitLab default model' do
        let(:offered_model_ref) { nil }

        it 'sends no identifier without fetching the model definitions', :aggregate_failures do
          is_expected.to include(identifier: nil)
          expect(::Ai::ModelSelection::ModelDefinitions).not_to have_received(:fetch)
        end
      end
    end
  end
end
