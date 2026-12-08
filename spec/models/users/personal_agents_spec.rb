# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Users::PersonalAgents, feature_category: :permissions do
  describe '.agent?' do
    let_it_be(:owner) { create(:user) }

    it 'is true for a service account with an owner' do
      agent = create(:user, :service_account)
      agent.user_detail.update!(provisioned_by_user: owner)

      expect(described_class.agent?(agent)).to be(true)
    end

    it 'is false for a service account without an owner' do
      expect(described_class.agent?(create(:user, :service_account))).to be(false)
    end

    it 'is false for a human user' do
      expect(described_class.agent?(owner)).to be(false)
    end

    it 'is false for no user' do
      expect(described_class.agent?(nil)).to be(false)
    end
  end

  describe '.contribution_author_ids' do
    let_it_be_with_reload(:owner) { create(:user) }
    let_it_be(:agent) { create(:user, :service_account).tap { |a| a.user_detail.update!(provisioned_by_user: owner) } }

    before_all do
      create(:user, :service_account).user_detail.update!(provisioned_by_user: create(:user))
    end

    context 'when the user includes their agents\' contributions' do
      before do
        owner.user_preference.update!(include_agent_contributions: true)
      end

      it 'returns the user and their agents' do
        expect(described_class.contribution_author_ids(owner)).to contain_exactly(owner.id, agent.id)
      end

      User::BLOCKED_STATES.each do |state|
        it "excludes agents in the #{state} state" do
          create(:user, :service_account, state: state).user_detail.update!(provisioned_by_user: owner)

          expect(described_class.contribution_author_ids(owner)).to contain_exactly(owner.id, agent.id)
        end
      end

      it 'excludes agents with a private profile' do
        create(:user, :service_account, private_profile: true).user_detail.update!(provisioned_by_user: owner)

        expect(described_class.contribution_author_ids(owner)).to contain_exactly(owner.id, agent.id)
      end

      it 'returns the first MAX_AGENTS_PER_OWNER agents by id' do
        stub_const("#{described_class}::MAX_AGENTS_PER_OWNER", 1)
        create(:user, :service_account).user_detail.update!(provisioned_by_user: owner)

        expect(described_class.contribution_author_ids(owner)).to eq([owner.id, agent.id])
      end

      context 'when the personal_agents feature flag is disabled' do
        before do
          stub_feature_flags(personal_agents: false)
        end

        it 'returns only the user' do
          expect(described_class.contribution_author_ids(owner)).to eq([owner.id])
        end
      end
    end

    context 'when the user does not include their agents\' contributions' do
      it 'returns only the user' do
        expect(described_class.contribution_author_ids(owner)).to eq([owner.id])
      end
    end
  end
end
