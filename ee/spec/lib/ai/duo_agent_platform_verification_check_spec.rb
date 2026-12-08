# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::DuoAgentPlatformVerificationCheck, :use_clean_rails_memory_store_caching,
  feature_category: :duo_agent_platform do
  describe '.agentic_chat_verification_check_enabled?' do
    let_it_be(:user) { create(:admin) }

    let(:probe_result) { instance_double(CloudConnector::StatusChecks::Probes::DuoAgentPlatformProbe) }

    subject(:can_run) do
      described_class.agentic_chat_verification_check_enabled?(user, :read_functional_verification_check)
    end

    before do
      allow(Ability).to receive(:allowed?).with(user, :read_functional_verification_check).and_return(true)
      allow(CloudConnector::StatusChecks::Probes::DuoAgentPlatformProbe).to receive(:new)
        .with(user, deployment: :self_hosted).and_return(probe_result)
      allow(probe_result).to receive(:execute).and_return(
        instance_double(CloudConnector::StatusChecks::Probes::ProbeResult, success?: true)
      )
    end

    context 'when the user is not allowed, and the probe succeeds' do
      before do
        allow(Ability).to receive(:allowed?).with(user, :read_functional_verification_check).and_return(false)
      end

      it { is_expected.to be(false) }

      it 'does not run the probe' do
        expect(CloudConnector::StatusChecks::Probes::DuoAgentPlatformProbe).not_to receive(:new)

        can_run
      end
    end

    context 'when the user is allowed and the probe fails' do
      before do
        allow(probe_result).to receive(:execute).and_return(
          instance_double(CloudConnector::StatusChecks::Probes::ProbeResult, success?: false)
        )
      end

      it { is_expected.to be(false) }
    end

    context 'when the user is allowed and the probe succeeds' do
      it { is_expected.to be(true) }
    end

    it 'caches the probe result per user' do
      can_run

      expect(CloudConnector::StatusChecks::Probes::DuoAgentPlatformProbe).not_to receive(:new)

      described_class.agentic_chat_verification_check_enabled?(user, :read_functional_verification_check)
    end

    it 'probes again for a different user' do
      can_run

      other_user = create(:admin)
      allow(Ability).to receive(:allowed?).with(other_user, :read_functional_verification_check).and_return(true)
      allow(CloudConnector::StatusChecks::Probes::DuoAgentPlatformProbe).to receive(:new)
        .with(other_user, deployment: :self_hosted).and_return(probe_result)

      expect(CloudConnector::StatusChecks::Probes::DuoAgentPlatformProbe).to receive(:new)
        .with(other_user, deployment: :self_hosted)

      described_class.agentic_chat_verification_check_enabled?(other_user, :read_functional_verification_check)
    end
  end
end
