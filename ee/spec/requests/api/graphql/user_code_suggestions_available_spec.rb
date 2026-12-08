# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Querying user code suggestions access',
  :clean_gitlab_redis_cache, feature_category: :code_suggestions do
  include GraphqlHelpers

  let(:fields) do
    <<~GRAPHQL
      duoCodeSuggestionsAvailable
    GRAPHQL
  end

  let(:query) do
    graphql_query_for('currentUser', fields)
  end

  subject(:graphql_response) { graphql_data.dig('currentUser', 'duoCodeSuggestionsAvailable') }

  context 'when user is not logged in' do
    let(:current_user) { nil }

    it 'returns an empty response' do
      post_graphql(query, current_user: current_user)

      expect(graphql_response).to be_nil
    end
  end

  context 'when user is logged in' do
    let_it_be(:current_user) { create(:user) }

    before do
      allow(Ability).to receive(:allowed?).and_call_original
      allow(Ability).to receive(:allowed?)
        .with(current_user, :access_code_suggestions, any_args)
        .and_return(user_can_access_code_suggestions)
    end

    context 'when user has access to code suggestions' do
      let(:user_can_access_code_suggestions) { true }

      it 'returns true' do
        post_graphql(query, current_user: current_user)

        expect(graphql_response).to be(true)
      end

      context 'when feature flag is off' do
        before do
          stub_feature_flags(ai_duo_code_suggestions_switch: false)
        end

        it 'returns false' do
          post_graphql(query, current_user: current_user)

          expect(graphql_response).to be(false)
        end
      end

      context 'when a namespace gives the user a seat', :use_clean_rails_redis_caching do
        let_it_be(:purchase) { create(:gitlab_subscription_add_on_purchase, :duo_pro) }

        before do
          stub_saas_features(gitlab_com_subscriptions: true)
          create(:gitlab_subscription_user_add_on_assignment, user: current_user, add_on_purchase: purchase)
        end

        it 'returns true' do
          post_graphql(query, current_user: current_user)

          expect(graphql_response).to be(true)
        end

        context 'when that namespace turned Code Suggestions off' do
          before do
            NamespaceSetting.find_by(namespace_id: purchase.namespace_id)
              .update!(duo_code_suggestions_availability: false)
          end

          it 'returns false' do
            post_graphql(query, current_user: current_user)

            expect(graphql_response).to be(false)
          end
        end
      end
    end

    context 'when user does not have access to code suggestions' do
      let(:user_can_access_code_suggestions) { false }

      it 'returns false' do
        post_graphql(query, current_user: current_user)

        expect(graphql_response).to be(false)
      end
    end
  end
end
