# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Query', :saas, feature_category: :groups_and_projects do
  include GraphqlHelpers

  let_it_be(:user) { create(:user) }
  let_it_be(:target_namespace) { create(:group_with_plan, plan: :premium_plan) }
  let_it_be(:subscription_history) { create(:gitlab_subscription_history, namespace: target_namespace) }

  describe '.namespace' do
    subject(:namespace_query) { post_graphql(query, current_user: current_user) }

    let(:current_user) { user }
    let(:query_fields) { all_graphql_fields_for('Namespace') }
    let(:query_result) { graphql_data['namespace'] }
    let(:query) do
      graphql_query_for(:namespace, { 'fullPath' => target_namespace.full_path }, query_fields)
    end

    before do
      namespace_query
    end

    describe 'subscription_history' do
      let(:query_fields) do
        <<-GQL
        subscriptionHistory {
          nodes {
            createdAt
            startDate
            endDate
            seats
            seatsInUse
            maxSeatsUsed
            changeType
          }
        }
        GQL
      end

      it 'does not return any data if user is not an owner' do
        expect(query_result["subscriptionHistory"]["nodes"].first).to be_nil
      end

      context 'when user is a namespace owner' do
        before_all do
          target_namespace.add_owner(user)
        end

        it 'fetches the expected subscription_history data' do
          expect(query_result["subscriptionHistory"]["nodes"].first).to eq({
            'createdAt' => subscription_history.created_at.strftime('%Y-%m-%dT%H:%M:%SZ'),
            'startDate' => subscription_history.start_date,
            'endDate' => subscription_history.end_date,
            'seats' => subscription_history.seats,
            'seatsInUse' => subscription_history.seats_in_use,
            'maxSeatsUsed' => subscription_history.max_seats_used,
            'changeType' => subscription_history.change_type
          })
        end
      end

      context 'when the namespace is the personal namespace of the user' do
        let_it_be(:namespace_owner) { create(:user, :with_namespace) }
        let_it_be(:personal_history) { create(:gitlab_subscription_history, namespace: namespace_owner.namespace) }

        let(:current_user) { namespace_owner }
        let(:query) do
          graphql_query_for(:namespace, { 'fullPath' => namespace_owner.namespace.full_path }, query_fields)
        end

        it 'fetches the subscription history of the personal namespace' do
          expect(query_result['subscriptionHistory']['nodes'].pluck('seats')).to eq([personal_history.seats])
        end
      end

      context 'when user is an auditor' do
        let(:current_user) { create(:auditor) }

        it 'fetches the subscription history' do
          expect(query_result['subscriptionHistory']['nodes'].pluck('seats')).to eq([subscription_history.seats])
        end
      end
    end

    describe 'plan field' do
      context 'when user has admin ability' do
        before_all do
          target_namespace.add_owner(user)
        end

        it 'returns plan field' do
          expect(query_result['plan']).to include({
            'isPaid' => true,
            'name' => 'premium',
            'title' => 'Premium'
          })
        end
      end

      context 'when user does not have admin ability' do
        before_all do
          target_namespace.add_developer(user)
        end

        it 'returns plan field as nil' do
          expect(query_result['plan']).to be_nil
        end
      end
    end
  end

  describe '.namespace plan with a granular token' do
    let_it_be(:private_group) { create(:group_with_plan, :private, plan: :premium_plan, owners: user) }

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      :read_namespace do
      let(:boundary_object) { private_group }
      let(:query) { graphql_query_for(:namespace, { 'fullPath' => private_group.full_path }, 'plan { name }') }
      let(:request) { post_graphql(query, token: { personal_access_token: pat }) }
      let(:skipped_data_path) { %i[namespace plan name] }
    end
  end

  describe '.namespace subscriptionHistory with a granular token' do
    let_it_be(:private_group) { create(:group_with_plan, :private, plan: :premium_plan, owners: user) }
    let_it_be(:private_group_history) { create(:gitlab_subscription_history, namespace: private_group) }

    let(:boundary_object) { private_group }
    let(:request) { post_graphql(query, token: { personal_access_token: pat }) }
    let(:query) do
      graphql_query_for(:namespace, { 'fullPath' => private_group.full_path },
        'subscriptionHistory { nodes { seats } }')
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL', [:read_namespace, :read_gitlab_subscription]

    it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_namespace do
      let(:parent_data_path) { %i[namespace] }
      let(:field_data_path) { %i[namespace subscription_history] }
    end

    context 'when the token can read the subscription' do
      let(:pat) do
        create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(boundary_object),
          permissions: [:read_namespace, :read_gitlab_subscription].map do |permission|
            ::Authz::PermissionGroups::Assignable.preferred_for_permission(permission).name
          end)
      end

      it 'returns the subscription history', :aggregate_failures do
        request

        expect_graphql_errors_to_be_empty
        expect(graphql_data_at(:namespace, :subscription_history, :nodes, :seats))
          .to match_array(private_group.gitlab_subscription_histories.map(&:seats))
        expect(graphql_data_at(:namespace, :subscription_history, :nodes)).to be_present
      end
    end
  end

  describe '.namespace subscriptionHistory of a personal namespace with a granular token' do
    let_it_be(:user) { create(:user, :with_namespace) }
    let_it_be(:personal_history) { create(:gitlab_subscription_history, namespace: user.namespace) }

    let(:boundary_object) { :user }
    let(:request) { post_graphql(query, token: { personal_access_token: pat }) }
    let(:query) do
      graphql_query_for(:namespace, { 'fullPath' => user.namespace.full_path },
        'subscriptionHistory { nodes { seats } }')
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL', [:read_namespace, :read_gitlab_subscription]

    it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_namespace do
      let(:parent_data_path) { %i[namespace] }
      let(:field_data_path) { %i[namespace subscription_history] }
    end

    context 'when the token can read the subscription' do
      let(:pat) do
        create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(boundary_object),
          permissions: [:read_namespace, :read_gitlab_subscription].map do |permission|
            ::Authz::PermissionGroups::Assignable.preferred_for_permission(permission).name
          end)
      end

      it 'returns the subscription history of the personal namespace', :aggregate_failures do
        request

        expect_graphql_errors_to_be_empty
        expect(graphql_data_at(:namespace, :subscription_history, :nodes, :seats)).to eq([personal_history.seats])
      end
    end
  end
end
