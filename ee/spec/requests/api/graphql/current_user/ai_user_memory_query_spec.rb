# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Query.currentUser.aiUserMemory', feature_category: :duo_agent_platform do
  include GraphqlHelpers

  let_it_be(:user) { create(:user) }
  let_it_be(:group) { create(:group, :private) }
  let_it_be(:organization) { create(:organization) }

  let(:current_user) { user }
  let(:scope_args) { { namespace_id: group.to_global_id.to_s } }
  let(:query) do
    graphql_query_for(
      :current_user, {}, query_graphql_field(:ai_user_memory, scope_args, 'content updatedAt createdAt')
    )
  end

  let(:ai_user_memory) { graphql_data_at(:current_user, :ai_user_memory) }

  before_all do
    group.add_developer(user)
    create(:organization_user, organization: organization, user: user)
  end

  context 'on GitLab.com' do
    before do
      stub_saas_features(gitlab_com_subscriptions: true)
    end

    context 'when a memory is stored for the group' do
      before_all do
        create(:namespace_ai_user_memory, user: user, namespace: group, content: 'concise reviews')
      end

      it 'returns the memory' do
        post_graphql(query, current_user: current_user)

        expect(ai_user_memory).to include('content' => 'concise reviews')
      end

      it_behaves_like 'authorizing granular token permissions for GraphQL', [:read_user, :read_ai_user_memory] do
        let(:boundary_object) { :user }
        let(:request) { post_graphql(query, token: { personal_access_token: pat }) }
      end

      context 'when the feature flag is disabled' do
        before do
          stub_feature_flags(duo_user_memory: false)
        end

        it 'returns null' do
          post_graphql(query, current_user: current_user)

          expect(ai_user_memory).to be_nil
        end
      end
    end

    it 'returns null when no memory is stored' do
      post_graphql(query, current_user: current_user)

      expect(ai_user_memory).to be_nil
    end

    context 'when the user is not a member of the group' do
      let(:scope_args) { { namespace_id: create(:group, :public).to_global_id.to_s } }

      it 'returns null' do
        post_graphql(query, current_user: current_user)

        expect(ai_user_memory).to be_nil
      end
    end

    context 'when the namespace is a subgroup' do
      let(:scope_args) { { namespace_id: create(:group, :private, parent: group).to_global_id.to_s } }

      it 'returns null' do
        create(:namespace_ai_user_memory, user: user, namespace: group, content: 'concise reviews')

        post_graphql(query, current_user: current_user)

        expect(ai_user_memory).to be_nil
      end
    end

    context 'with organizationId' do
      let(:scope_args) { { organization_id: organization.to_global_id.to_s } }

      it 'returns null' do
        create(:organization_ai_user_memory, user: user, organization: organization, content: 'org prefs')

        post_graphql(query, current_user: current_user)

        expect(ai_user_memory).to be_nil
      end
    end
  end

  context 'on self-managed' do
    before do
      stub_saas_features(gitlab_com_subscriptions: false)
    end

    context 'with organizationId' do
      let(:scope_args) { { organization_id: organization.to_global_id.to_s } }

      it 'returns the organization memory' do
        create(:organization_ai_user_memory, user: user, organization: organization, content: 'org prefs')

        post_graphql(query, current_user: current_user)

        expect(ai_user_memory).to include('content' => 'org prefs')
      end

      context 'when the user does not belong to the organization' do
        let(:scope_args) { { organization_id: create(:organization).to_global_id.to_s } }

        it 'returns null' do
          post_graphql(query, current_user: current_user)

          expect(ai_user_memory).to be_nil
        end
      end
    end

    context 'with namespaceId' do
      it 'returns the memory of the group organization' do
        create(:organization_ai_user_memory, user: user, organization: group.organization, content: 'org prefs')

        post_graphql(query, current_user: current_user)

        expect(ai_user_memory).to include('content' => 'org prefs')
      end
    end
  end

  context 'with both namespaceId and organizationId' do
    let(:scope_args) do
      { namespace_id: group.to_global_id.to_s, organization_id: organization.to_global_id.to_s }
    end

    it 'returns an argument error' do
      post_graphql(query, current_user: current_user)

      expect_graphql_errors_to_include(/namespaceId, organizationId/)
    end
  end

  context 'without namespaceId or organizationId' do
    let(:query) do
      graphql_query_for(:current_user, {}, query_graphql_field(:ai_user_memory, {}, 'content'))
    end

    it 'returns an argument error' do
      post_graphql(query, current_user: current_user)

      expect_graphql_errors_to_include(/namespaceId, organizationId/)
    end
  end
end
