# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Auth::PersonalAgent, :request_store, feature_category: :system_access do
  let_it_be_with_reload(:owner) { create(:user) }
  let_it_be_with_reload(:agent) { create(:user, :personal_agent, provisioned_by_user: owner) }
  let(:token) { create(:granular_pat, user: agent) }

  describe '.link_from_personal_access_token!' do
    subject(:link) { described_class.link_from_personal_access_token!(token) }

    it 'returns the owner and links the agent to it for authentication' do
      expect(link).to eq(owner)

      identity = ::Gitlab::Auth::Identity.currently_linked
      expect(identity.primary_user).to eq(agent)
      expect(identity.scoped_user).to eq(owner)
      expect(identity.link_context).to eq(:authentication)
    end

    it 'does not mark the owner for a second permission check as the agent' do
      link

      expect(owner.composite_identity_enforced?).to be(false)
    end

    context 'when the token belongs to another user' do
      let(:token) { create(:granular_pat, user: owner) }

      it 'returns the token user without linking anyone' do
        expect(link).to eq(owner)
        expect(::Gitlab::Auth::Identity.currently_linked).to be_nil
      end
    end

    context 'when the token belongs to a service account without an owner' do
      let(:service_account) { create(:user, :service_account) }
      let(:token) { create(:granular_pat, user: service_account) }

      it 'returns the service account without linking anyone' do
        expect(link).to eq(service_account)
        expect(::Gitlab::Auth::Identity.currently_linked).to be_nil
      end
    end

    shared_examples 'a refused link' do |reason|
      it "refuses with #{reason}" do
        expect { link }.to raise_error(described_class::RefusedError) { |error| expect(error.reason).to eq(reason) }
        expect(::Gitlab::Auth::Identity.currently_linked).to be_nil
      end
    end

    context 'when personal agents are disabled for the owner' do
      before do
        stub_feature_flags(personal_agents: create(:user))
      end

      it_behaves_like 'a refused link', :personal_agents_disabled
    end

    context 'when the token is a legacy token' do
      let(:token) { create(:personal_access_token, user: agent) }

      it_behaves_like 'a refused link', :legacy_token
    end

    context 'when the agent is not active' do
      before do
        agent.deactivate!
      end

      it_behaves_like 'a refused link', :agent_inactive
    end

    %i[block! deactivate! ban!].each do |transition|
      context "when the owner is #{transition.to_s.delete('!')}ed" do
        before do
          owner.public_send(transition)
        end

        it_behaves_like 'a refused link', :owner_inactive
      end
    end
  end

  describe '.acting_for?' do
    it 'is true for the owner while its agent is linked for authentication' do
      described_class.link_from_personal_access_token!(token)

      expect(described_class.acting_for?(owner)).to be(true)
    end

    it 'is false when no agent is linked' do
      expect(described_class.acting_for?(owner)).to be(false)
    end

    it 'is false for a Duo composite identity' do
      duo_account = create(:user, :ai_service_account)
      ::Gitlab::Auth::Identity.new(duo_account).link!(owner, context: :authentication)

      expect(described_class.acting_for?(owner)).to be(false)
    end

    it 'is false for anything that is not a user' do
      expect(described_class.acting_for?(nil)).to be(false)
      expect(described_class.acting_for?(build(:deploy_token))).to be(false)
    end
  end

  describe '.refusal_reason' do
    it 'names the reason a link was refused' do
      error = described_class::RefusedError.new(:agent_inactive)

      expect(described_class.refusal_reason(error)).to eq('personal_agent_agent_inactive')
    end

    it 'names any other identity error' do
      error = ::Gitlab::Auth::Identity::IdentityError.new('already linked')

      expect(described_class.refusal_reason(error)).to eq('personal_agent_identity_link_failed')
    end
  end

  describe '.acting_user' do
    it 'returns the owner for an agent' do
      expect(described_class.acting_user(agent)).to eq(owner)
    end

    it 'returns other users unchanged' do
      expect(described_class.acting_user(owner)).to eq(owner)
      expect(described_class.acting_user(nil)).to be_nil
    end
  end
end
