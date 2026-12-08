# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::DuoWorkflows::AgentPresence, feature_category: :duo_agent_platform do
  let_it_be(:root) { create(:group) }
  let_it_be(:human) { build_stubbed(:user) }
  let_it_be(:service_account) { build_stubbed(:service_account) }

  describe '.session_user_as_author?' do
    it 'is true when both agent presence flags are enabled for the root namespace' do
      expect(described_class.session_user_as_author?(root)).to be(true)
    end

    it 'is false when agent_presence_note_author is enabled for another root namespace only' do
      stub_feature_flags(agent_presence_note_author: create(:group))

      expect(described_class.session_user_as_author?(root)).to be(false)
    end

    it 'is false when only agent_presence_note_author is enabled' do
      stub_feature_flags(agent_presence_consolidation: false)

      expect(described_class.session_user_as_author?(root)).to be(false)
    end
  end

  describe '.output_author' do
    subject(:output_author) do
      described_class.output_author(
        posting_user, service_account_id: service_account.id, session_user: human, root: root
      )
    end

    let(:posting_user) { service_account }

    it 'returns the session user for what the service account posts' do
      expect(output_author).to eq(human)
    end

    context 'when another user posts' do
      let(:posting_user) { build_stubbed(:user) }

      it 'keeps the poster' do
        expect(output_author).to eq(posting_user)
      end
    end

    context 'when agent_presence_note_author is disabled' do
      before do
        stub_feature_flags(agent_presence_note_author: false)
      end

      it 'keeps the service account' do
        expect(output_author).to eq(service_account)
      end
    end
  end
end
