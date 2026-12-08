# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::Conversation::ThreadPolicy, feature_category: :chat_engine do
  subject(:policy) { described_class.new(current_user, thread) }

  let_it_be(:user) { create(:user) }
  let_it_be(:other_user) { create(:user) }
  let_it_be(:thread) { create(:ai_conversation_thread, user: user) }
  let(:current_user) { user }

  describe 'read_duo_conversation' do
    context 'when the thread belongs to the user' do
      it { expect_allowed(:read_duo_conversation) }
    end

    context 'when the thread belongs to another user' do
      let(:current_user) { other_user }

      it { expect_disallowed(:read_duo_conversation) }
    end

    context 'when user is nil' do
      let(:current_user) { nil }

      it { expect_disallowed(:read_duo_conversation) }
    end
  end

  describe 'delete_duo_conversation' do
    context 'when the thread belongs to the user' do
      it { expect_allowed(:delete_duo_conversation) }
    end

    context 'when the thread belongs to another user' do
      let(:current_user) { other_user }

      it { expect_disallowed(:delete_duo_conversation) }
    end

    context 'when user is nil' do
      let(:current_user) { nil }

      it { expect_disallowed(:delete_duo_conversation) }
    end
  end
end
