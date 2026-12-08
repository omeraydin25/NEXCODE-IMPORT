# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::DuoAgentPlatform, feature_category: :dap_code_review do
  let_it_be(:group) { create(:group) }
  let_it_be(:project) { create(:project, group: group) }
  let_it_be(:user) { create(:user, developer_of: project) }

  let(:container) { project }
  let(:duo_features_enabled) { true }
  let(:user_allowed_to_use_duo_agent_platform) { true }

  before do
    allow(container).to receive(:duo_features_enabled).and_return(duo_features_enabled)

    allow_next_instance_of(::Ai::UserAuthorizer, user) do |authorizer|
      allow(authorizer).to receive(:allowed_to_use?)
        .with(:duo_agent_platform, root_namespace: group)
        .and_return(user_allowed_to_use_duo_agent_platform)
    end

    allow_next_instance_of(::Ai::FeatureSettingSelectionService) do |service|
      allow(service).to receive(:execute).and_return(ServiceResponse.success(payload: nil))
    end
  end

  describe '.configured?' do
    subject(:configured) { described_class.configured?(user: user, container: container) }

    context 'when duo_features_enabled is false' do
      let(:duo_features_enabled) { false }

      it { is_expected.to be(false) }
    end

    context 'when SaaS or self-managed using cloud-connected models' do
      it { is_expected.to be(true) }
    end

    it 'selects the Agents & flows setting by default' do
      expect(::Ai::FeatureSettingSelectionService).to receive(:new)
        .with(user, :duo_agent_platform, group).and_call_original

      configured
    end

    context 'with a feature' do
      subject(:configured) do
        described_class.configured?(user: user, container: container, feature: 'review_merge_request_dap')
      end

      it 'selects the setting for that feature' do
        expect(::Ai::FeatureSettingSelectionService).to receive(:new)
          .with(user, 'review_merge_request_dap', group).and_call_original

        configured
      end

      context 'when only that feature uses a self-hosted model and no self-hosted DWS URL is configured' do
        before do
          create(:ai_feature_setting, feature: :review_merge_request_dap,
            self_hosted_model: create(:ai_self_hosted_model, model: :mistral))

          allow_next_instance_of(::Ai::FeatureSettingSelectionService) do |service|
            allow(service).to receive(:execute).and_call_original
          end
          allow(::Gitlab::DuoWorkflow::Client).to receive(:self_hosted_url).and_return(nil)
        end

        it { is_expected.to be(false) }
      end
    end

    context 'when self-managed using a non-self-hosted feature setting' do
      before do
        feature_setting = instance_double(::Ai::FeatureSetting, self_hosted?: false)
        allow_next_instance_of(::Ai::FeatureSettingSelectionService) do |service|
          allow(service).to receive(:execute).and_return(ServiceResponse.success(payload: feature_setting))
        end
      end

      it { is_expected.to be(true) }
    end

    context 'when self-managed using self-hosted models' do
      let(:feature_setting) do
        build(:ai_feature_setting, :duo_agent_platform,
          self_hosted_model: build(:ai_self_hosted_model, model: :mistral))
      end

      before do
        allow_next_instance_of(::Ai::FeatureSettingSelectionService) do |service|
          allow(service).to receive(:execute).and_return(ServiceResponse.success(payload: feature_setting))
        end
      end

      context 'when no self-hosted DWS URL is configured' do
        before do
          allow(::Gitlab::DuoWorkflow::Client).to receive(:self_hosted_url).and_return(nil)
        end

        it { is_expected.to be(false) }
      end

      context 'when a self-hosted DWS URL is configured' do
        before do
          allow(::Gitlab::DuoWorkflow::Client).to receive(:self_hosted_url).and_return('https://dws.example.com')
        end

        it { is_expected.to be(true) }
      end
    end
  end

  describe '.available?' do
    subject(:available) { described_class.available?(user: user, container: container) }

    context 'when not configured' do
      let(:duo_features_enabled) { false }

      it { is_expected.to be(false) }
    end

    context 'when configured' do
      context 'and the user is allowed to use duo_agent_platform' do
        it { is_expected.to be(true) }
      end

      context 'and the user is not allowed to use duo_agent_platform' do
        let(:user_allowed_to_use_duo_agent_platform) { false }

        it { is_expected.to be(false) }
      end
    end

    it 'passes the feature to configured?' do
      expect(described_class).to receive(:configured?)
        .with(user: user, container: container, feature: 'review_merge_request_dap').and_return(true)

      described_class.available?(user: user, container: container, feature: 'review_merge_request_dap')
    end
  end
end
