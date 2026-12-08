# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'SpendProfileMembersAdd mutation', :clean_gitlab_redis_rate_limiting,
  feature_category: :consumables_cost_management do
  using RSpec::Parameterized::TableSyntax

  include_context 'with a spend profile mutation'

  # The shared examples run on a group, an organization and the instance; the member must be valid in each.
  let(:member) { scope_args[:organization_id] ? organization_owner : owner }

  let(:mutation_name) { :spend_profile_members_add }
  let(:cdot_mutation_name) { :spendProfileMembersAdd }
  let(:mutation_args) { { id: '7', user_ids: [member.to_global_id.to_s] } }
  let(:client_method) { :add_spend_profile_members }
  let(:client_args) { { id: '7', entity_ids: [member.id.to_s], move_from_other_profiles: false } }

  let(:cdot_success_response) do
    {
      success: true,
      addedEntityIds: client_args[:entity_ids],
      alreadyMemberEntityIds: [],
      movedMembers: [],
      spendProfile: spend_profile
    }
  end

  let(:members_fields) do
    <<~FIELDS
      addedMembers { userId user { username } }
      alreadyMembers { userId user { username } }
      movedMembers {
        userId
        user { username }
        previousSpendProfile { id name }
      }
      memberErrors {
        userId
        user { username }
        reason
        message
        currentSpendProfile { id name }
      }
      spendProfile { id }
      errors
    FIELDS
  end

  def member_json(user)
    { 'userId' => user.to_global_id.to_s, 'user' => { 'username' => user.username } }
  end

  it_behaves_like 'a spend profile mutation'

  context 'on GitLab.com', :saas_gitlab_com_subscriptions do
    let_it_be(:other_member) { create(:user) }
    let_it_be(:moved_member) { create(:user) }

    let(:current_user) { owner }
    let(:member) { developer }
    let(:previous_spend_profile) do
      { id: '3', name: 'Team B', sharedCap: nil, sharedCapEnabled: false, isDefault: false }
    end

    let(:mutation) { graphql_mutation(mutation_name, mutation_input, members_fields) }

    before_all do
      root_group.add_developer(other_member)
      root_group.add_developer(moved_member)
    end

    context 'when CustomersDot adds, keeps and moves users' do
      let(:mutation_args) do
        { id: '7', user_ids: [member, other_member, moved_member].map { |u| u.to_global_id.to_s },
          move_from_other_profiles: true }
      end

      let(:client_args) do
        { id: '7', entity_ids: [member, other_member, moved_member].map { |u| u.id.to_s },
          move_from_other_profiles: true }
      end

      let(:cdot_success_response) do
        {
          success: true,
          addedEntityIds: [member.id.to_s, moved_member.id.to_s],
          alreadyMemberEntityIds: [other_member.id.to_s],
          movedMembers: [{ entityId: moved_member.id.to_s, previousSpendProfile: previous_spend_profile }],
          spendProfile: spend_profile
        }
      end

      it 'returns the users and the spend profile each moved user came from', :aggregate_failures do
        client = stub_client

        post_graphql_mutation(mutation, current_user: current_user)

        expect(client).to have_received(:add_spend_profile_members).with(**client_args)
        expect(mutation_response['errors']).to eq([])
        expect(mutation_response['memberErrors']).to eq([])
        expect(mutation_response['addedMembers']).to match_array([member_json(member), member_json(moved_member)])
        expect(mutation_response['alreadyMembers']).to eq([member_json(other_member)])
        expect(mutation_response['movedMembers']).to eq([
          member_json(moved_member).merge('previousSpendProfile' => { 'id' => '3', 'name' => 'Team B' })
        ])
        expect(mutation_response['spendProfile']).to eq({ 'id' => '7' })
      end

      # Loading every billed user of a large group is slow, so only the listed users may be checked.
      it 'checks namespace membership only for the listed users', :aggregate_failures do
        stub_client
        allow(Namespaces::BilledUsersFinder).to receive(:new).and_call_original
        expect(Namespaces::BilledUsersFinder).not_to receive(:new).with(root_group)
        expect(Namespaces::BilledUsersFinder).to receive(:new)
          .with(root_group, user_ids: contain_exactly(member.id, other_member.id, moved_member.id))
          .and_call_original

        post_graphql_mutation(mutation, current_user: current_user)

        expect(mutation_response['errors']).to eq([])
      end

      context 'with a fine-grained token without read_user' do
        let(:pat) do
          create(:granular_pat, user: current_user, boundary: ::Authz::Boundary.for(root_group),
            permissions: [::Authz::PermissionGroups::Assignable.preferred_for_permission(
              :update_subscription_usage_cap).name])
        end

        it 'still returns the user IDs, with the users null', :aggregate_failures do
          stub_client

          post_graphql_mutation(mutation, token: { personal_access_token: pat })

          expect(mutation_response['addedMembers']).to match_array([member, moved_member].map do |user|
            { 'userId' => user.to_global_id.to_s, 'user' => nil }
          end)
          expect(mutation_response['movedMembers']).to contain_exactly(
            a_hash_including('userId' => moved_member.to_global_id.to_s, 'user' => nil)
          )
        end

        it 'returns the users null in memberErrors' do
          stub_client(response: {
            success: false,
            errors: ['1 user is already in another spend profile'],
            memberErrors: [{ entityId: member.id.to_s, reason: 'IN_OTHER_SPEND_PROFILE',
                             message: "Already in spend profile 'Team B'", currentSpendProfile: nil }]
          })

          post_graphql_mutation(mutation, token: { personal_access_token: pat })

          expect(mutation_response['memberErrors']).to contain_exactly(
            a_hash_including('userId' => member.to_global_id.to_s, 'user' => nil)
          )
        end
      end
    end

    context 'when the user is a guest of the top-level group' do
      let(:member) { guest }

      it 'adds the guest' do
        stub_client

        post_graphql_mutation(mutation, current_user: current_user)

        expect(mutation_response['addedMembers']).to eq([member_json(guest)])
      end
    end

    context 'when CustomersDot returns a user GitLab did not send' do
      let(:cdot_success_response) do
        {
          success: true,
          addedEntityIds: [non_existing_record_id.to_s],
          alreadyMemberEntityIds: [non_existing_record_id.to_s],
          movedMembers: [{ entityId: non_existing_record_id.to_s, previousSpendProfile: previous_spend_profile }],
          spendProfile: spend_profile
        }
      end

      it 'returns the user ID with a null user', :aggregate_failures do
        stub_client

        post_graphql_mutation(mutation, current_user: current_user)

        missing_user = { 'userId' => "gid://gitlab/User/#{non_existing_record_id}", 'user' => nil }
        expect(mutation_response['addedMembers']).to eq([missing_user])
        expect(mutation_response['alreadyMembers']).to eq([missing_user])
        expect(mutation_response['movedMembers'])
          .to eq([missing_user.merge('previousSpendProfile' => { 'id' => '3', 'name' => 'Team B' })])
      end
    end

    context 'when users are in another spend profile' do
      let(:summary) { '1 user is already in another spend profile. Pass moveFromOtherProfiles: true to move them' }

      let(:cdot_failure_response) do
        {
          success: false,
          errors: [summary],
          memberErrors: [{
            entityId: member.id.to_s,
            reason: 'IN_OTHER_SPEND_PROFILE',
            message: "Already in spend profile 'Team B'",
            currentSpendProfile: previous_spend_profile
          }]
        }
      end

      it 'returns the summary in errors and each user in memberErrors', :aggregate_failures do
        stub_client(response: cdot_failure_response)

        post_graphql_mutation(mutation, current_user: current_user)

        expect(mutation_response['errors']).to eq([summary])
        expect(mutation_response['memberErrors']).to eq([member_json(member).merge(
          'reason' => 'IN_OTHER_SPEND_PROFILE',
          'message' => "Already in spend profile 'Team B'",
          'currentSpendProfile' => { 'id' => '3', 'name' => 'Team B' }
        )])
        expect(mutation_response.values_at('addedMembers', 'alreadyMembers', 'movedMembers', 'spendProfile'))
          .to all(be_nil)
      end
    end

    context 'when CustomersDot rejects an entity ID' do
      it 'passes the reason through without a current spend profile' do
        stub_client(response: {
          success: false,
          errors: ['1 entity ID is invalid'],
          memberErrors: [{ entityId: member.id.to_s, reason: 'INVALID_ENTITY_ID', message: 'Entity ID is invalid',
                           currentSpendProfile: nil }]
        })

        post_graphql_mutation(mutation, current_user: current_user)

        expect(mutation_response['memberErrors']).to eq([member_json(member).merge(
          'reason' => 'INVALID_ENTITY_ID',
          'message' => 'Entity ID is invalid',
          'currentSpendProfile' => nil
        )])
      end
    end

    context 'when CustomersDot returns a reason GitLab does not know' do
      it 'returns OTHER with the CustomersDot message' do
        stub_client(response: {
          success: false,
          errors: ['1 user cannot be added'],
          memberErrors: [{ entityId: member.id.to_s, reason: 'SOME_NEW_REASON', message: 'User cannot be added',
                           currentSpendProfile: nil }]
        })

        post_graphql_mutation(mutation, current_user: current_user)

        expect(mutation_response['memberErrors']).to eq([member_json(member).merge(
          'reason' => 'OTHER',
          'message' => 'User cannot be added',
          'currentSpendProfile' => nil
        )])
      end
    end

    context 'when CustomersDot returns an error for the whole request' do
      it 'returns it with no member errors', :aggregate_failures do
        stub_client(response: { success: false, errors: ["Users can't be added to the default spend profile"],
                                memberErrors: [] })

        post_graphql_mutation(mutation, current_user: current_user)

        expect(mutation_response['errors']).to eq(["Users can't be added to the default spend profile"])
        expect(mutation_response['memberErrors']).to eq([])
      end
    end

    context 'when the same user is given twice' do
      let(:mutation_args) { { id: '7', user_ids: [member.to_global_id.to_s] * 2 } }

      it 'sends the user once' do
        client = stub_client

        post_graphql_mutation(mutation, current_user: current_user)

        expect(client).to have_received(:add_spend_profile_members).with(**client_args)
      end
    end

    context 'with more than the maximum number of user IDs' do
      let(:max_user_ids) { Mutations::GitlabSubscriptions::BudgetCaps::SpendProfiles::MembersAdd::MAX_USER_IDS }
      let(:mutation_args) do
        { id: '7', user_ids: Array.new(max_user_ids + 1) { |i| "gid://gitlab/User/#{i + 1}" } }
      end

      it 'returns an error without calling CustomersDot', :aggregate_failures do
        client = stub_client

        post_graphql_mutation(mutation, current_user: current_user)

        expect_graphql_errors_to_include("Cannot add more than #{max_user_ids} users at once")
        expect(client).not_to have_received(:add_spend_profile_members)
      end

      context 'when the user is not allowed' do
        let(:current_user) { maintainer }

        it 'denies access before checking the limit' do
          post_graphql_mutation(mutation, current_user: current_user)

          expect_graphql_errors_to_include(/does not exist or you don't have permission/)
        end
      end

      context 'when the feature flag is disabled' do
        before do
          stub_feature_flags(spend_profiles_graphql_api: false)
        end

        it 'reports the flag before checking the limit' do
          post_graphql_mutation(mutation, current_user: current_user)

          expect_graphql_errors_to_include(/spend_profiles_graphql_api feature flag is disabled/)
        end
      end
    end

    context 'with exactly the maximum number of user IDs' do
      before do
        stub_const('Mutations::GitlabSubscriptions::BudgetCaps::SpendProfiles::MembersAdd::MAX_USER_IDS', 2)
      end

      let(:mutation_args) { { id: '7', user_ids: [member, other_member].map { |u| u.to_global_id.to_s } } }
      let(:client_args) do
        { id: '7', entity_ids: [member, other_member].map { |u| u.id.to_s }, move_from_other_profiles: false }
      end

      it 'calls CustomersDot' do
        client = stub_client

        post_graphql_mutation(mutation, current_user: current_user)

        expect(client).to have_received(:add_spend_profile_members).with(**client_args)
      end
    end

    context 'with invalid user IDs' do
      context 'when a user does not exist' do
        let(:mutation_args) { { id: '7', user_ids: [member.to_global_id.to_s, 'gid://gitlab/User/0'] } }

        it 'lists the missing users without calling CustomersDot', :aggregate_failures do
          client = stub_client

          post_graphql_mutation(mutation, current_user: current_user)

          expect_graphql_errors_to_include('Users not found: gid://gitlab/User/0')
          expect(client).not_to have_received(:add_spend_profile_members)
        end
      end

      context 'when a user is not a member of the top-level group' do
        let(:mutation_args) { { id: '7', user_ids: [member.to_global_id.to_s, non_member.to_global_id.to_s] } }

        it 'lists the non-members without calling CustomersDot', :aggregate_failures do
          client = stub_client

          post_graphql_mutation(mutation, current_user: current_user)

          expect_graphql_errors_to_include("Users are not part of the namespace: #{non_member.to_global_id}")
          expect(client).not_to have_received(:add_spend_profile_members)
        end
      end

      context 'when a user is a bot or service account of the top-level group' do
        where(user_type: %i[project_bot service_account])

        with_them do
          let(:member) { create(:user, user_type).tap { |user| root_group.add_developer(user) } }

          it 'rejects the user without calling CustomersDot', :aggregate_failures do
            client = stub_client

            post_graphql_mutation(mutation, current_user: current_user)

            expect_graphql_errors_to_include("Users are not part of the namespace: #{member.to_global_id}")
            expect(client).not_to have_received(:add_spend_profile_members)
          end
        end
      end

      where(:user_ids, :error) do
        [] | /userIds is too short \(minimum is 1\)/
        nil | /SpendProfileMembersAddInput! was provided invalid value for userIds/
      end

      with_them do
        let(:mutation_args) { { id: '7', user_ids: user_ids } }

        it 'returns a validation error without calling CustomersDot' do
          expect(Gitlab::SubscriptionPortal::SubscriptionUsageClient).not_to receive(:new)

          post_graphql_mutation(mutation, current_user: current_user)

          expect_graphql_errors_to_include(error)
        end
      end

      context 'when moveFromOtherProfiles is null' do
        let(:mutation_args) { { id: '7', user_ids: [member.to_global_id.to_s], move_from_other_profiles: nil } }

        it 'returns a validation error' do
          post_graphql_mutation(mutation, current_user: current_user)

          expect_graphql_errors_to_include(/moveFromOtherProfiles can't be null/)
        end
      end
    end

    it 'loads the users without a query per user' do
      users = create_list(:user, 3).each { |user| root_group.add_developer(user) }
      client = instance_double(Gitlab::SubscriptionPortal::SubscriptionUsageClient)
      allow(Gitlab::SubscriptionPortal::SubscriptionUsageClient).to receive(:new).and_return(client)
      allow(client).to receive(:add_spend_profile_members) do |entity_ids:, **|
        { success: true, addedEntityIds: entity_ids, alreadyMemberEntityIds: [], movedMembers: [],
          spendProfile: spend_profile }
      end
      mutation_for = ->(members) do
        graphql_mutation(mutation_name,
          scope_args.merge(id: '7', user_ids: members.map { |user| user.to_global_id.to_s }), members_fields)
      end

      control = ActiveRecord::QueryRecorder.new do
        post_graphql_mutation(mutation_for.call([member]), current_user: current_user)
      end

      expect { post_graphql_mutation(mutation_for.call(users), current_user: current_user) }
        .not_to exceed_query_limit(control)
      expect(mutation_response['addedMembers'].size).to eq(3)
    end

    context 'when the user is an admin', :enable_admin_mode do
      let(:current_user) { admin }

      it 'returns the added members' do
        stub_client

        post_graphql_mutation(mutation, current_user: current_user)

        expect(mutation_response['addedMembers']).to eq([member_json(member)])
      end
    end

    context 'when an admin adds a user who is not in the top-level group', :enable_admin_mode do
      let(:current_user) { admin }
      let(:mutation_args) { { id: '7', user_ids: [admin.to_global_id.to_s] } }

      it 'still requires the users to be members of the top-level group' do
        post_graphql_mutation(mutation, current_user: current_user)

        expect_graphql_errors_to_include("Users are not part of the namespace: #{admin.to_global_id}")
      end
    end
  end

  context 'with an organization', :saas_gitlab_com_subscriptions do
    let_it_be(:org_subscription) { create(:organization_gitlab_subscription) }
    let_it_be(:organization) { org_subscription.organization }
    let_it_be(:organization_owner) { create(:user, owner_of: organization) }

    let(:current_user) { organization_owner }
    let(:scope_args) { { organization_id: organization.to_global_id.to_s } }
    let(:mutation) { graphql_mutation(mutation_name, mutation_input, members_fields) }

    it 'returns the added members' do
      stub_client(namespace_id: org_subscription.gitlab_subscription.namespace.id)

      post_graphql_mutation(mutation, current_user: current_user)

      expect(mutation_response['addedMembers']).to eq([member_json(organization_owner)])
    end

    context 'when a user is not a member of the organization' do
      let(:mutation_args) { { id: '7', user_ids: [organization_owner, non_member].map { |u| u.to_global_id.to_s } } }

      it 'lists the non-members without calling CustomersDot', :aggregate_failures do
        client = stub_client(namespace_id: org_subscription.gitlab_subscription.namespace.id)

        post_graphql_mutation(mutation, current_user: current_user)

        expect_graphql_errors_to_include("Users are not part of the organization: #{non_member.to_global_id}")
        expect(client).not_to have_received(:add_spend_profile_members)
      end
    end
  end

  context 'on self-managed' do
    let(:license) { build(:license) }
    let(:current_user) { admin }
    let(:scope_args) { {} }
    let(:mutation) { graphql_mutation(mutation_name, mutation_input, members_fields) }

    before do
      allow(License).to receive_messages(billable_license: license, current: license)
    end

    context 'when the user is not a member of any group', :enable_admin_mode do
      let(:mutation_args) { { id: '7', user_ids: [non_member.to_global_id.to_s] } }
      let(:client_args) { { id: '7', entity_ids: [non_member.id.to_s], move_from_other_profiles: false } }

      it 'checks only that the user exists', :aggregate_failures do
        client = stub_client(license_key: license.data, namespace_id: nil)

        post_graphql_mutation(mutation, current_user: current_user)

        expect(client).to have_received(:add_spend_profile_members).with(**client_args)
        expect(mutation_response['addedMembers']).to eq([member_json(non_member)])
      end
    end

    context 'when a user does not exist', :enable_admin_mode do
      let(:mutation_args) { { id: '7', user_ids: ['gid://gitlab/User/0'] } }

      it 'lists the missing users' do
        post_graphql_mutation(mutation, current_user: current_user)

        expect_graphql_errors_to_include('Users not found: gid://gitlab/User/0')
      end
    end
  end
end
