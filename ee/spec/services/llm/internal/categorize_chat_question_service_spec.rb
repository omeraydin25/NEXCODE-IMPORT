# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Llm::Internal::CategorizeChatQuestionService, :saas, feature_category: :chat_engine do
  let_it_be(:group, freeze: false) { create(:group_with_plan, :public, plan: :ultimate_plan) }
  let_it_be(:user, freeze: false) { create(:user, developer_of: group) }
  let_it_be(:resource, freeze: false) { user }

  let(:options) { {} }
  let(:action_name) { :categorize_question }

  subject { described_class.new(user, resource, options) }

  describe '#execute' do
    context 'when the user is allowed to use Duo Chat' do
      before do
        allow_next_instance_of(::Ai::UserAuthorizer) do |authorizer|
          allow(authorizer).to receive(:allowed_to_use?).with(:duo_chat).and_return(true)
        end
      end

      it_behaves_like 'schedules completion worker'
    end

    context 'when the user is not allowed to use Duo Chat' do
      before do
        allow_next_instance_of(::Ai::UserAuthorizer) do |authorizer|
          allow(authorizer).to receive(:allowed_to_use?).with(:duo_chat).and_return(false)
        end
      end

      it_behaves_like 'does not schedule completion worker'
    end
  end
end
