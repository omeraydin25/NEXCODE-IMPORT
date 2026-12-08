# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Delete an AI conversation thread', feature_category: :chat_engine do
  include GraphqlHelpers

  let_it_be(:user) { create(:user) }
  let_it_be(:other_user) { create(:user) }
  let_it_be(:thread) { create(:ai_conversation_thread, user: user) }
  let_it_be(:other_thread) { create(:ai_conversation_thread, user: other_user) }

  let(:current_user) { user }
  let(:mutation) { graphql_mutation(:deleteConversationThread, { 'threadId' => thread.to_global_id.to_s }) }
  let(:mutation_response) { graphql_mutation_response(:delete_conversation_thread) }

  context 'when the user owns the thread' do
    it_behaves_like 'authorizing granular token permissions for GraphQL', :delete_duo_conversation do
      let(:boundary_object) { :user }
      let(:authz_mutation) do
        graphql_mutation(:delete_conversation_thread, { thread_id: thread.to_global_id.to_s }, 'errors')
      end

      let(:request) { post_graphql_mutation(authz_mutation, token: { personal_access_token: pat }) }
    end

    context 'with a granular token' do
      let(:pat) { create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(:user), permissions: assignables) }
      let(:request) { post_graphql_mutation(mutation, token: { personal_access_token: pat }) }

      context 'when it holds the deprecated delete_conversation_thread' do
        let(:assignables) { [:delete_conversation_thread] }

        it 'deletes the thread', :aggregate_failures do
          expect { request }.to change { Ai::Conversation::Thread.exists?(thread.id) }.from(true).to(false)

          expect_graphql_errors_to_be_empty
          expect(mutation_response['errors']).to be_empty
        end
      end

      context 'when it holds only read_duo_conversation' do
        let(:assignables) { [:read_duo_conversation] }

        it 'does not delete the thread and names the new permission', :aggregate_failures do
          expect { request }.not_to change { Ai::Conversation::Thread.exists?(thread.id) }.from(true)

          expect(graphql_errors).to contain_exactly(
            a_hash_including('message' => a_string_including('[Duo Conversation: Delete]'))
          )
        end
      end
    end

    it 'deletes the thread' do
      expect do
        post_graphql_mutation(mutation, current_user: current_user)
      end.to change { Ai::Conversation::Thread.count }.by(-1)

      expect(response).to have_gitlab_http_status(:success)
      expect(mutation_response['errors']).to be_empty
    end
  end

  context 'when the user does not own the thread' do
    let(:thread) { other_thread }

    it_behaves_like 'a mutation that returns a top-level access error'
  end

  context 'when the thread does not exist' do
    before do
      thread.destroy!
    end

    it_behaves_like 'a mutation that returns a top-level access error'
  end
end
