# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::ModelSelection::AutoRouting, feature_category: :"self-hosted_models" do
  using RSpec::Parameterized::TableSyntax

  let_it_be(:user) { create(:user) }
  let_it_be_with_reload(:group) { create(:group) }
  let_it_be(:subgroup) { create(:group, parent: group) }

  describe '.enabled?' do
    let(:namespace) { nil }

    subject(:enabled) { described_class.enabled?(user, namespace: namespace) }

    context 'when duo_developer_model_routing is enabled for the user' do
      before do
        stub_feature_flags(duo_developer_model_routing: user)
      end

      context 'on GitLab.com', :saas_gitlab_com_subscriptions do
        where(:namespace_name, :experiment_features_enabled, :auto_model_routing_enabled, :expected) do
          :group    | true  | true  | true
          :group    | true  | false | false
          :group    | true  | nil   | false
          :group    | false | true  | false
          :subgroup | true  | true  | true
          :subgroup | false | true  | false
          nil       | true  | true  | false
        end

        with_them do
          let(:namespace) { namespace_name && public_send(namespace_name) }

          before do
            group.namespace_settings.update!(experiment_features_enabled: experiment_features_enabled)
            group.ai_settings.update!(auto_model_routing_enabled: auto_model_routing_enabled)
          end

          it { is_expected.to be(expected) }
        end
      end

      context 'on self-managed' do
        where(:namespace_name, :instance_beta_enabled, :auto_model_routing_enabled, :expected) do
          nil    | true  | true  | true
          nil    | true  | false | false
          nil    | true  | nil   | false
          nil    | false | true  | false
          :group | true  | true  | true
          :group | false | true  | false
        end

        with_them do
          let(:namespace) { namespace_name && public_send(namespace_name) }

          before do
            stub_application_setting(
              instance_level_ai_beta_features_enabled: instance_beta_enabled,
              auto_model_routing_enabled: auto_model_routing_enabled
            )
          end

          it { is_expected.to be(expected) }
        end
      end
    end

    context 'when Feature preview and Auto model routing are on' do
      before do
        stub_application_setting(instance_level_ai_beta_features_enabled: true, auto_model_routing_enabled: true)
      end

      context 'when duo_developer_model_routing is enabled for another user only' do
        let_it_be(:other_user) { create(:user) }

        before do
          stub_feature_flags(duo_developer_model_routing: other_user)
        end

        it { is_expected.to be(false) }
      end

      context 'when duo_developer_model_routing is disabled' do
        before do
          stub_feature_flags(duo_developer_model_routing: false)
        end

        it { is_expected.to be(false) }
      end
    end
  end

  describe '.auto_model_routing_enabled?', :saas_gitlab_com_subscriptions do
    it 'returns false when the namespace is nil' do
      expect(described_class.send(:auto_model_routing_enabled?, nil)).to be(false)
    end
  end
end
