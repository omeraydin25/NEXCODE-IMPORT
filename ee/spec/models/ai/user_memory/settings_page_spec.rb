# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::UserMemory::SettingsPage, feature_category: :duo_agent_platform do
  describe '.available_for?' do
    let(:user) { build_stubbed(:user) }
    let(:can_use_agentic_chat) { true }

    subject(:available) { described_class.available_for?(user) }

    before do
      allow(Ability).to receive(:allowed?).and_call_original
      allow(Ability).to receive(:allowed?).with(user, :access_duo_agentic_chat).and_return(can_use_agentic_chat)
    end

    it { is_expected.to be(true) }

    context 'when there is no user' do
      let(:user) { nil }

      it { is_expected.to be(false) }
    end

    context 'when the user is not a human' do
      let(:user) { build_stubbed(:user, :service_account) }

      it { is_expected.to be(false) }
    end

    context 'when the duo_user_memory feature flag is disabled' do
      before do
        stub_feature_flags(duo_user_memory: false)
      end

      it { is_expected.to be(false) }
    end

    context 'when the duo_user_memory feature flag is enabled for another user' do
      before do
        stub_feature_flags(duo_user_memory: build_stubbed(:user))
      end

      it { is_expected.to be(false) }
    end

    context 'when the user cannot use Duo Agentic Chat' do
      let(:can_use_agentic_chat) { false }

      it { is_expected.to be(false) }
    end
  end
end
