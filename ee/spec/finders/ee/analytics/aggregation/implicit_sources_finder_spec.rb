# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Analytics::Aggregation::ImplicitSourcesFinder, feature_category: :value_stream_management do
  let_it_be(:organization) { create(:organization) }
  let_it_be(:user) { create(:user) }
  let_it_be(:enabled_root) { create(:group, organization: organization, reporters: user) }
  let_it_be(:disabled_root) { create(:group, organization: organization, reporters: user) }

  let(:params) { { organization: organization, with_duo_agent_platform_enabled: true } }

  subject(:execute) { described_class.new(user, params).execute }

  before_all do
    create(:namespace_ai_settings, namespace: enabled_root, duo_agent_platform_enabled: true)
    create(:namespace_ai_settings, namespace: disabled_root, duo_agent_platform_enabled: false)
  end

  context 'when filtering by Duo Agent Platform on GitLab.com', :saas_gitlab_com_subscriptions do
    it 'skips top-level groups that turned Duo Agent Platform off' do
      expect(execute).to eq([enabled_root])
    end

    context 'when with_duo_agent_platform_enabled is false' do
      let(:params) { super().merge(with_duo_agent_platform_enabled: false) }

      it 'does not filter' do
        expect(execute).to match_array([disabled_root, enabled_root])
      end
    end
  end

  context 'when filtering by Duo Agent Platform on a self-managed instance' do
    include_context 'with current_organization setting'

    before do
      ::Ai::Setting.for_organization(current_organization).update!(duo_agent_platform_enabled: instance_enabled)
    end

    context 'when Duo Agent Platform is on for the instance' do
      let(:instance_enabled) { true }

      it 'does not filter' do
        expect(execute).to match_array([disabled_root, enabled_root])
      end
    end

    context 'when Duo Agent Platform is off for the instance' do
      let(:instance_enabled) { false }

      it { is_expected.to be_empty }
    end
  end
end
