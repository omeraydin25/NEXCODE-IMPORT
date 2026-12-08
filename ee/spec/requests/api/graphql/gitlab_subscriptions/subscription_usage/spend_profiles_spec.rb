# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Query.subscriptionUsage.budgetCaps spend profiles', feature_category: :consumables_cost_management do
  include GraphqlHelpers

  let_it_be(:admin) { create(:admin) }
  let_it_be(:owner) { create(:user) }
  let_it_be(:maintainer) { create(:user) }
  let_it_be(:developer) { create(:user) }
  let_it_be(:guest) { create(:user) }
  let_it_be(:non_member) { create(:user) }
  let_it_be(:root_group) do
    create(:group, owners: owner, maintainers: maintainer, developers: developer, guests: guest)
  end

  let_it_be(:member1) { create(:user) }
  let_it_be(:member2) { create(:user) }
  let_it_be(:member3) { create(:user) }

  let(:default_profile) do
    { id: '1', isDefault: true, name: 'Everyone', sharedCap: nil, sharedCapEnabled: false,
      membersCount: nil, sharedCreditsUsed: 12.5 }
  end

  let(:team_profile) do
    { id: '7', isDefault: false, name: 'Team A', sharedCap: 500.0, sharedCapEnabled: true,
      membersCount: 3, sharedCreditsUsed: 0.0 }
  end

  let(:other_team_profile) do
    { id: '8', isDefault: false, name: 'Team B', sharedCap: nil, sharedCapEnabled: false,
      membersCount: 0, sharedCreditsUsed: 0.0 }
  end

  let(:cdot_spend_profiles) { [default_profile, team_profile, other_team_profile] }
  let(:client) { instance_double(Gitlab::SubscriptionPortal::SubscriptionUsageClient) }
  let(:scope_args) { { namespace_path: root_group.full_path } }

  let(:profile_fields) { 'id name sharedCap sharedCapEnabled isDefault membersCount sharedCreditsUsed' }
  let(:budget_caps_fields) { "spendProfiles { #{profile_fields} }" }
  let(:query) do
    graphql_query_for(:subscription_usage, scope_args, query_graphql_field(:budget_caps, {}, budget_caps_fields))
  end

  def budget_caps
    graphql_data_at(:subscription_usage, :budget_caps)
  end

  before do
    allow(Gitlab::SubscriptionPortal::SubscriptionUsageClient).to receive(:new).and_return(client)
    allow(client).to receive(:get_spend_profiles).and_return({ success: true, spendProfiles: cdot_spend_profiles })
    allow(client).to receive(:get_spend_profile) do |id:, **|
      { success: true, spendProfile: cdot_spend_profiles&.find { |profile| profile[:id] == id } }
    end
  end

  def profile_with_members(*users, profile: team_profile, has_next_page: false, end_cursor: nil)
    members = {
      nodes: users.map { |user| { entityId: user.is_a?(User) ? user.id.to_s : user.to_s } },
      pageInfo: { hasNextPage: has_next_page, hasPreviousPage: false, startCursor: nil, endCursor: end_cursor }
    }

    { success: true, spendProfile: profile.merge(members: members) }
  end

  shared_examples 'returns the spend profiles' do
    it 'returns every spend profile with its usage in the CustomersDot order' do
      post_graphql(query, current_user: current_user)

      expect(graphql_errors).to be_nil
      expect(budget_caps['spendProfiles']).to eq(cdot_spend_profiles.map(&:deep_stringify_keys))
    end
  end

  shared_examples 'denies access without fetching spend profiles' do
    it 'returns a resource not available error' do
      post_graphql(query, current_user: current_user)

      expect(graphql_data_at(:subscription_usage)).to be_nil
      expect_graphql_errors_to_include(/does not exist or you don't have permission/)
      expect(client).not_to have_received(:get_spend_profiles)
    end
  end

  shared_examples 'reports the disabled feature flag without fetching spend profiles' do
    it 'returns null and an error naming the flag' do
      post_graphql(query, current_user: current_user)

      expect(budget_caps['spendProfiles']).to be_nil
      expect_graphql_errors_to_include(/spend_profiles_graphql_api feature flag is disabled/)
      expect(client).not_to have_received(:get_spend_profiles)
    end
  end

  context 'on GitLab.com (namespace scope)', :saas_gitlab_com_subscriptions do
    context 'when the user is a top-level group Owner' do
      let(:current_user) { owner }

      it_behaves_like 'returns the spend profiles'

      it 'calls CustomersDot for the group' do
        post_graphql(query, current_user: current_user)

        expect(Gitlab::SubscriptionPortal::SubscriptionUsageClient)
          .to have_received(:new).with(hash_including(namespace_id: root_group.id))
      end

      context 'when there are no spend profiles' do
        let(:cdot_spend_profiles) { [] }

        it 'returns an empty list' do
          post_graphql(query, current_user: current_user)

          expect(budget_caps['spendProfiles']).to eq([])
        end
      end

      context 'when CustomersDot budget controls are off' do
        let(:cdot_spend_profiles) { nil }
        let(:budget_caps_fields) { "spendProfiles { id } spendProfile(id: \"7\") { id }" }

        it 'returns null without errors' do
          post_graphql(query, current_user: current_user)

          expect(graphql_errors).to be_nil
          expect(budget_caps).to eq('spendProfiles' => nil, 'spendProfile' => nil)
        end
      end

      context 'when CustomersDot returns an error' do
        before do
          allow(client).to receive(:get_spend_profiles)
            .and_raise(Gitlab::SubscriptionPortal::SubscriptionUsageClient::ResponseError, 'Received an error')
        end

        it 'returns an internal server error' do
          post_graphql(query, current_user: current_user)

          expect(graphql_errors.first['message']).to start_with('Internal server error')
        end
      end

      describe 'spendProfile' do
        let(:budget_caps_fields) { "spendProfile(id: \"#{spend_profile_id}\") { #{profile_fields} }" }
        let(:spend_profile_id) { '7' }

        it 'returns the spend profile with the ID without fetching the list' do
          post_graphql(query, current_user: current_user)

          expect(graphql_errors).to be_nil
          expect(budget_caps['spendProfile']).to eq(team_profile.deep_stringify_keys)
          expect(client).to have_received(:get_spend_profile).with(id: '7', members_request: nil)
          expect(client).not_to have_received(:get_spend_profiles)
        end

        context 'with the default spend profile' do
          let(:spend_profile_id) { '1' }
          let(:budget_caps_fields) do
            "spendProfile(id: \"1\") { isDefault membersCount members { nodes { userId } } }"
          end

          it 'returns no members count and no members, without fetching members' do
            post_graphql(query, current_user: current_user)

            expect(budget_caps['spendProfile'])
              .to eq('isDefault' => true, 'membersCount' => nil, 'members' => { 'nodes' => [] })
            expect(client).to have_received(:get_spend_profile).once
          end
        end

        context 'when no spend profile has the ID' do
          let(:spend_profile_id) { '999' }

          it 'returns null without errors' do
            post_graphql(query, current_user: current_user)

            expect(graphql_errors).to be_nil
            expect(budget_caps['spendProfile']).to be_nil
          end
        end

        context 'when CustomersDot returns an error' do
          it 'returns an internal server error' do
            allow(client).to receive(:get_spend_profile)
              .and_raise(Gitlab::SubscriptionPortal::SubscriptionUsageClient::ResponseError, 'Received an error')

            post_graphql(query, current_user: current_user)

            expect(graphql_errors.first['message']).to start_with('Internal server error')
          end
        end
      end

      describe 'members' do
        let(:members_fields) { 'nodes { userId user { id username } } pageInfo { hasNextPage endCursor }' }
        let(:members_args) { 'first: 2' }
        let(:budget_caps_fields) do
          "spendProfile(id: \"7\") { members(#{members_args}) { #{members_fields} } }"
        end

        let(:members_limit_error) do
          '"members" field can be requested only for 1 GitlabSubscriptionSpendProfile(s) at a time.'
        end

        def members
          graphql_dig_at(budget_caps, :spend_profile, :members)
        end

        it 'returns the members over two pages, fetching each with the spend profile', :aggregate_failures do
          first_page = { entity_ids: nil, args: { first: 2 } }
          second_page = { entity_ids: nil, args: { first: 2, after: 'cursor-2' } }
          allow(client).to receive(:get_spend_profile).with(id: '7', members_request: first_page)
            .and_return(profile_with_members(member1, member2, has_next_page: true, end_cursor: 'cursor-2'))
          allow(client).to receive(:get_spend_profile).with(id: '7', members_request: second_page)
            .and_return(profile_with_members(member3))

          post_graphql(query, current_user: current_user)

          expect(graphql_errors).to be_nil
          expect(members['nodes']).to eq([
            { 'userId' => member1.to_global_id.to_s,
              'user' => { 'id' => member1.to_global_id.to_s, 'username' => member1.username } },
            { 'userId' => member2.to_global_id.to_s,
              'user' => { 'id' => member2.to_global_id.to_s, 'username' => member2.username } }
          ])
          expect(members['pageInfo']).to eq('hasNextPage' => true, 'endCursor' => 'cursor-2')

          post_graphql(
            graphql_query_for(:subscription_usage, scope_args, query_graphql_field(:budget_caps, {},
              "spendProfile(id: \"7\") { members(first: 2, after: \"cursor-2\") { #{members_fields} } }")),
            current_user: current_user
          )

          expect(members['nodes'].pluck('userId')).to eq([member3.to_global_id.to_s])
          expect(members['pageInfo']).to eq('hasNextPage' => false, 'endCursor' => nil)
          # The client caches by ID and members request, so each page is one CustomersDot call.
          expect(client).to have_received(:get_spend_profile).with(id: '7', members_request: first_page).twice
          expect(client).to have_received(:get_spend_profile).with(id: '7', members_request: second_page).twice
          expect(client).not_to have_received(:get_spend_profiles)
        end

        context 'when members are selected twice with different arguments' do
          let(:budget_caps_fields) do
            'spendProfile(id: "7") { ' \
              'a: members(first: 1) { nodes { userId } } b: members(first: 2) { nodes { userId } } }'
          end

          it 'returns the first selection only and an error for the other', :aggregate_failures do
            allow(client).to receive(:get_spend_profile)
              .with(id: '7', members_request: { entity_ids: nil, args: { first: 1 } })
              .and_return(profile_with_members(member1))

            post_graphql(query, current_user: current_user)

            expect_graphql_errors_to_include(members_limit_error)
            expect(client).to have_received(:get_spend_profile).with(id: '7', members_request: nil)
            expect(client).to have_received(:get_spend_profile).twice
            expect(graphql_dig_at(budget_caps, :spend_profile, :a, :nodes).size).to eq(1)
            expect(graphql_dig_at(budget_caps, :spend_profile, :b)).to be_nil
          end
        end

        context 'when members are selected in a fragment' do
          let(:query) do
            <<~GQL
              query {
                subscriptionUsage(namespacePath: "#{root_group.full_path}") {
                  budgetCaps { spendProfile(id: "7") { ...memberFields } }
                }
              }

              fragment memberFields on GitlabSubscriptionSpendProfile { members(first: 2) { nodes { userId } } }
            GQL
          end

          it 'fetches them with the spend profile' do
            allow(client).to receive(:get_spend_profile)
              .with(id: '7', members_request: { entity_ids: nil, args: { first: 2 } })
              .and_return(profile_with_members(member1))

            post_graphql(query, current_user: current_user)

            expect(graphql_errors).to be_nil
            expect(members['nodes']).to eq([{ 'userId' => member1.to_global_id.to_s }])
          end
        end

        context 'when spendProfile is requested twice' do
          let(:budget_caps_fields) do
            'a: spendProfile(id: "7") { members { nodes { userId } } } ' \
              'b: spendProfile(id: "8") { members { nodes { userId } } }'
          end

          it 'returns the first one only and an error for the other', :aggregate_failures do
            allow(client).to receive(:get_spend_profile)
              .with(id: '7', members_request: { entity_ids: nil, args: {} })
              .and_return(profile_with_members(member1))

            post_graphql(query, current_user: current_user)

            expect_graphql_errors_to_include(
              '"spendProfile" field can be requested only for 1 GitlabSubscriptionBudgetCaps(s) at a time.'
            )
            # The client caches by ID and members request, so this is one CustomersDot call.
            expect(client).to have_received(:get_spend_profile).twice
            expect(client).to have_received(:get_spend_profile)
              .with(id: '7', members_request: { entity_ids: nil, args: {} }).twice
            expect(graphql_dig_at(budget_caps, :a, :members, :nodes)).to eq([{ 'userId' => member1.to_global_id.to_s }])
            expect(graphql_dig_at(budget_caps, :b)).to be_nil
          end
        end

        context 'when filtering by user IDs' do
          let(:members_args) { "userIds: [\"#{member1.to_global_id}\", \"#{member3.to_global_id}\"]" }

          it 'passes the user IDs to CustomersDot' do
            allow(client).to receive(:get_spend_profile)
              .with(id: '7', members_request: { entity_ids: [member1.id.to_s, member3.id.to_s], args: {} })
              .and_return(profile_with_members(member1))

            post_graphql(query, current_user: current_user)

            expect(members['nodes'].pluck('userId')).to eq([member1.to_global_id.to_s])
          end
        end

        context 'when filtering by more user IDs than allowed' do
          let(:query) do
            <<~GQL
              query($userIds: [UserID!]) {
                subscriptionUsage(namespacePath: "#{root_group.full_path}") {
                  budgetCaps { spendProfile(id: "7") { members(userIds: $userIds) { nodes { userId } } } }
                }
              }
            GQL
          end

          it 'returns an error without fetching members' do
            user_ids = Array.new(Types::BaseArgument::MAX_ARRAY_SIZE + 1) { |i| "gid://gitlab/User/#{i + 1}" }

            post_graphql(query, current_user: current_user, variables: { userIds: user_ids })

            expect_graphql_errors_to_include(/userIds is too long/)
            expect(client).to have_received(:get_spend_profile).once
            expect(client).to have_received(:get_spend_profile).with(id: '7', members_request: nil)
          end
        end

        context 'when a member no longer exists' do
          it 'returns the user ID without a user' do
            allow(client).to receive(:get_spend_profile).and_return(profile_with_members(non_existing_record_id))

            post_graphql(query, current_user: current_user)

            expect(members['nodes']).to eq([{ 'userId' => "gid://gitlab/User/#{non_existing_record_id}",
                                              'user' => nil }])
          end
        end

        context 'when a member left the group' do
          it 'still returns the user' do
            allow(client).to receive(:get_spend_profile).and_return(profile_with_members(non_member))

            post_graphql(query, current_user: current_user)

            expect(members['nodes'].pluck('user')).to eq([{ 'id' => non_member.to_global_id.to_s,
                                                            'username' => non_member.username }])
          end
        end

        context 'when members are requested for several spend profiles' do
          let(:cdot_spend_profiles) { [team_profile, other_team_profile] }
          let(:budget_caps_fields) { 'spendProfiles { id members { nodes { userId } } }' }

          it 'returns the members of the first one only and an error for the others', :aggregate_failures do
            allow(client).to receive(:get_spend_profile).and_return(profile_with_members(member1))

            post_graphql(query, current_user: current_user)

            expect_graphql_errors_to_include(members_limit_error)
            expect(client).to have_received(:get_spend_profile).once
              .with(id: '7', members_request: { entity_ids: nil, args: {} })
            expect(budget_caps['spendProfiles'].pluck('members'))
              .to eq([{ 'nodes' => [{ 'userId' => member1.to_global_id.to_s }] }, nil])
          end

          context 'with the default spend profile first' do
            let(:cdot_spend_profiles) { [default_profile, team_profile, other_team_profile] }

            it 'does not count the default spend profile', :aggregate_failures do
              allow(client).to receive(:get_spend_profile).and_return(profile_with_members(member1))

              post_graphql(query, current_user: current_user)

              expect_graphql_errors_to_include(members_limit_error)
              expect(client).to have_received(:get_spend_profile).once
                .with(id: '7', members_request: { entity_ids: nil, args: {} })
              expect(budget_caps['spendProfiles'].pluck('members'))
                .to eq([{ 'nodes' => [] }, { 'nodes' => [{ 'userId' => member1.to_global_id.to_s }] }, nil])
            end
          end
        end

        context 'when CustomersDot returns an error for the members' do
          it 'returns an internal server error' do
            allow(client).to receive(:get_spend_profile)
              .and_raise(Gitlab::SubscriptionPortal::SubscriptionUsageClient::ResponseError, 'Received an error')

            post_graphql(query, current_user: current_user)

            expect(graphql_errors.first['message']).to start_with('Internal server error')
          end
        end

        it 'avoids N+1 queries when loading the users' do
          allow(client).to receive(:get_spend_profile).and_return(profile_with_members(member1))

          control = ActiveRecord::QueryRecorder.new { post_graphql(query, current_user: owner) }

          allow(client).to receive(:get_spend_profile).and_return(profile_with_members(member1, member2, member3))

          expect { post_graphql(query, current_user: owner) }.not_to exceed_query_limit(control)
        end
      end

      context 'when the feature flag is disabled' do
        before do
          stub_feature_flags(spend_profiles_graphql_api: false)
        end

        it_behaves_like 'reports the disabled feature flag without fetching spend profiles'

        context 'with spendProfile' do
          let(:budget_caps_fields) { 'spendProfile(id: "7") { id }' }

          it 'returns null and an error naming the flag' do
            post_graphql(query, current_user: current_user)

            expect(budget_caps['spendProfile']).to be_nil
            expect_graphql_errors_to_include(/spend_profiles_graphql_api feature flag is disabled/)
            expect(client).not_to have_received(:get_spend_profile)
          end
        end
      end

      context 'when the feature flag is enabled for this group only' do
        before do
          stub_feature_flags(spend_profiles_graphql_api: root_group)
        end

        it_behaves_like 'returns the spend profiles'
      end

      context 'when the feature flag is enabled for another group only' do
        before do
          stub_feature_flags(spend_profiles_graphql_api: create(:group))
        end

        it_behaves_like 'reports the disabled feature flag without fetching spend profiles'
      end

      context 'when the namespace is a subgroup' do
        let(:scope_args) { { namespace_path: create(:group, parent: root_group).full_path } }

        it 'returns an error without fetching spend profiles' do
          post_graphql(query, current_user: current_user)

          expect(graphql_data_at(:subscription_usage)).to be_nil
          expect_graphql_errors_to_include('Subscription usage can only be queried on a root namespace')
          expect(client).not_to have_received(:get_spend_profiles)
        end
      end
    end

    where(:role) { %i[maintainer developer guest non_member] }

    with_them do
      let(:current_user) { public_send(role) }

      it_behaves_like 'denies access without fetching spend profiles'
    end

    context 'when no user is signed in' do
      let(:current_user) { nil }

      it_behaves_like 'denies access without fetching spend profiles'
    end

    context 'when the user is an admin', :enable_admin_mode do
      let(:current_user) { admin }

      it_behaves_like 'returns the spend profiles'
    end
  end

  context 'with an organization', :saas_gitlab_com_subscriptions do
    let_it_be(:org_subscription) { create(:organization_gitlab_subscription) }
    let_it_be(:organization) { org_subscription.organization }
    let_it_be(:billed_group) { org_subscription.gitlab_subscription.namespace }
    let_it_be(:organization_owner) { create(:user, owner_of: organization) }
    let_it_be(:billed_group_owner) { create(:user) }

    let(:scope_args) { { organization_id: organization.to_global_id.to_s } }

    before_all do
      billed_group.add_owner(billed_group_owner)
    end

    context 'when the user is an organization owner' do
      let(:current_user) { organization_owner }

      it_behaves_like 'returns the spend profiles'

      it 'calls CustomersDot for the billing group' do
        post_graphql(query, current_user: current_user)

        expect(Gitlab::SubscriptionPortal::SubscriptionUsageClient)
          .to have_received(:new).with(hash_including(namespace_id: billed_group.id))
      end

      context 'when the feature flag is enabled for the billing group' do
        before do
          stub_feature_flags(spend_profiles_graphql_api: billed_group)
        end

        it_behaves_like 'returns the spend profiles'
      end
    end

    context 'when the user owns the billing group and uses its path' do
      let(:current_user) { billed_group_owner }
      let(:scope_args) { { namespace_path: billed_group.full_path } }

      it_behaves_like 'returns the spend profiles'
    end
  end

  context 'on self-managed (instance scope)' do
    let(:license) { build(:license) }
    let(:scope_args) { {} }

    before do
      allow(License).to receive_messages(billable_license: license, current: license)
    end

    context 'when the user is an instance admin', :enable_admin_mode do
      let(:current_user) { admin }

      it_behaves_like 'returns the spend profiles'

      it 'calls CustomersDot with the license key' do
        post_graphql(query, current_user: current_user)

        expect(Gitlab::SubscriptionPortal::SubscriptionUsageClient)
          .to have_received(:new).with(hash_including(license_key: license.data))
      end

      context 'with members' do
        let(:budget_caps_fields) { 'spendProfile(id: "7") { members { nodes { userId } } }' }

        it 'returns the members' do
          allow(client).to receive(:get_spend_profile)
            .with(id: '7', members_request: { entity_ids: nil, args: {} }).and_return(profile_with_members(member1))

          post_graphql(query, current_user: current_user)

          expect(graphql_dig_at(budget_caps, :spend_profile, :members, :nodes))
            .to eq([{ 'userId' => member1.to_global_id.to_s }])
        end
      end

      context 'when the feature flag is disabled' do
        before do
          stub_feature_flags(spend_profiles_graphql_api: false)
        end

        it_behaves_like 'reports the disabled feature flag without fetching spend profiles'
      end
    end

    context 'when the user is not an admin' do
      let(:current_user) { owner }

      it_behaves_like 'denies access without fetching spend profiles'
    end
  end
end
