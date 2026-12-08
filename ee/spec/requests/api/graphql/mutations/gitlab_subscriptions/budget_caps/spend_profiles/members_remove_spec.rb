# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'SpendProfileMembersRemove mutation', :clean_gitlab_redis_rate_limiting,
  feature_category: :consumables_cost_management do
  using RSpec::Parameterized::TableSyntax

  include_context 'with a spend profile mutation'

  let_it_be(:member) { create(:user) }

  let(:mutation_name) { :spend_profile_members_remove }
  let(:cdot_mutation_name) { :spendProfileMembersRemove }
  let(:mutation_args) { { id: '7', user_ids: [member.to_global_id.to_s] } }
  let(:client_method) { :remove_spend_profile_members }
  let(:client_args) { { id: '7', entity_ids: [member.id.to_s] } }

  let(:cdot_success_response) do
    { success: true, removedEntityIds: [member.id.to_s], notMemberEntityIds: [], spendProfile: spend_profile }
  end

  let(:members_fields) do
    <<~FIELDS
      removedMembers { userId user { username } }
      notMembers { userId user { username } }
      spendProfile { id isDefault }
      errors
    FIELDS
  end

  def member_json(user)
    { 'userId' => user.to_global_id.to_s, 'user' => { 'username' => user.username } }
  end

  it_behaves_like 'a spend profile mutation'

  context 'on GitLab.com', :saas_gitlab_com_subscriptions do
    let_it_be(:not_member) { create(:user) }

    let(:current_user) { owner }
    let(:deleted_user_id) { non_existing_record_id.to_s }
    let(:mutation) { graphql_mutation(mutation_name, mutation_input, members_fields) }

    context 'when CustomersDot removes some users' do
      let(:mutation_args) do
        { id: '7',
          user_ids: [member.to_global_id.to_s, not_member.to_global_id.to_s, "gid://gitlab/User/#{deleted_user_id}"] }
      end

      let(:client_args) { { id: '7', entity_ids: [member.id.to_s, not_member.id.to_s, deleted_user_id] } }
      let(:cdot_success_response) do
        {
          success: true,
          removedEntityIds: [member.id.to_s, deleted_user_id],
          notMemberEntityIds: [not_member.id.to_s],
          spendProfile: spend_profile
        }
      end

      it 'removes users who are not group members or no longer exist', :aggregate_failures do
        client = stub_client

        post_graphql_mutation(mutation, current_user: current_user)

        expect(client).to have_received(:remove_spend_profile_members).with(**client_args)
        expect(mutation_response['errors']).to eq([])
        expect(mutation_response['removedMembers']).to eq([
          member_json(member),
          { 'userId' => "gid://gitlab/User/#{deleted_user_id}", 'user' => nil }
        ])
        expect(mutation_response['notMembers']).to eq([member_json(not_member)])
        expect(mutation_response['spendProfile']).to eq({ 'id' => '7', 'isDefault' => false })
      end

      context 'with a fine-grained token without read_user' do
        let(:pat) do
          create(:granular_pat, user: current_user, boundary: ::Authz::Boundary.for(root_group),
            permissions: [::Authz::PermissionGroups::Assignable.preferred_for_permission(
              :update_subscription_usage_cap).name])
        end

        it 'returns the user IDs with null users when the token cannot read users', :aggregate_failures do
          stub_client

          post_graphql_mutation(mutation, token: { personal_access_token: pat })

          expect(graphql_errors).to be_nil
          expect(mutation_response['removedMembers']).to match_array([member.id.to_s, deleted_user_id].map do |id|
            { 'userId' => "gid://gitlab/User/#{id}", 'user' => nil }
          end)
        end
      end
    end

    context 'when a user who no longer exists was not a member' do
      let(:mutation_args) { { id: '7', user_ids: ["gid://gitlab/User/#{deleted_user_id}"] } }
      let(:client_args) { { id: '7', entity_ids: [deleted_user_id] } }
      let(:cdot_success_response) do
        { success: true, removedEntityIds: [], notMemberEntityIds: [deleted_user_id], spendProfile: spend_profile }
      end

      it 'returns the user ID with a null user' do
        stub_client

        post_graphql_mutation(mutation, current_user: current_user)

        expect(mutation_response['notMembers']).to eq([{ 'userId' => "gid://gitlab/User/#{deleted_user_id}",
                                                         'user' => nil }])
      end
    end

    context 'when CustomersDot returns a user GitLab did not send' do
      let(:cdot_success_response) do
        {
          success: true,
          removedEntityIds: [deleted_user_id],
          notMemberEntityIds: [deleted_user_id],
          spendProfile: spend_profile
        }
      end

      it 'returns the user ID with a null user', :aggregate_failures do
        stub_client

        post_graphql_mutation(mutation, current_user: current_user)

        missing_user = { 'userId' => "gid://gitlab/User/#{deleted_user_id}", 'user' => nil }
        expect(mutation_response['removedMembers']).to eq([missing_user])
        expect(mutation_response['notMembers']).to eq([missing_user])
      end
    end

    context 'when the spend profile is the default spend profile' do
      let(:cdot_success_response) do
        {
          success: true,
          removedEntityIds: [],
          notMemberEntityIds: [member.id.to_s],
          spendProfile: spend_profile.merge(id: '1', name: 'Default', isDefault: true)
        }
      end

      it 'lists every user as not a member', :aggregate_failures do
        stub_client

        post_graphql_mutation(mutation, current_user: current_user)

        expect(mutation_response['removedMembers']).to eq([])
        expect(mutation_response['notMembers']).to eq([member_json(member)])
        expect(mutation_response['spendProfile']).to eq({ 'id' => '1', 'isDefault' => true })
      end
    end

    context 'when CustomersDot returns success without a spend profile' do
      let(:cdot_success_response) do
        { success: true, removedEntityIds: [member.id.to_s], notMemberEntityIds: [], spendProfile: nil }
      end

      it 'returns the members with a null spend profile', :aggregate_failures do
        stub_client

        post_graphql_mutation(mutation, current_user: current_user)

        expect(mutation_response['removedMembers']).to eq([member_json(member)])
        expect(mutation_response['spendProfile']).to be_nil
      end
    end

    it 'loads the users without a query per user', :aggregate_failures do
      users = create_list(:user, 3)
      client = instance_double(Gitlab::SubscriptionPortal::SubscriptionUsageClient)
      allow(Gitlab::SubscriptionPortal::SubscriptionUsageClient).to receive(:new).and_return(client)
      allow(client).to receive(:remove_spend_profile_members) do |entity_ids:, **|
        { success: true, removedEntityIds: entity_ids, notMemberEntityIds: [], spendProfile: spend_profile }
      end
      mutation_for = ->(members) do
        graphql_mutation(mutation_name,
          scope_args.merge(id: '7', user_ids: members.map { |user| user.to_global_id.to_s }), members_fields)
      end

      post_graphql_mutation(mutation_for.call([member]), current_user: current_user)

      control = ActiveRecord::QueryRecorder.new do
        post_graphql_mutation(mutation_for.call([member]), current_user: current_user)
      end

      expect { post_graphql_mutation(mutation_for.call(users), current_user: current_user) }
        .not_to exceed_query_limit(control)
      expect(mutation_response['removedMembers'].pluck('user')).to all(be_present)
      expect(mutation_response['removedMembers'].size).to eq(3)
    end

    context 'when the user is an admin', :enable_admin_mode do
      let(:current_user) { admin }

      it 'returns the removed members' do
        stub_client

        post_graphql_mutation(mutation, current_user: current_user)

        expect(mutation_response['removedMembers']).to eq([member_json(member)])
      end
    end

    context 'when CustomersDot returns an error' do
      it 'returns it with no user lists', :aggregate_failures do
        stub_client(response: { success: false, errors: ['Spend profile not found'] })

        post_graphql_mutation(mutation, current_user: current_user)

        expect(mutation_response['errors']).to eq(['Spend profile not found'])
        expect(mutation_response.values_at('removedMembers', 'notMembers', 'spendProfile')).to all(be_nil)
      end
    end

    context 'when the same user is given twice' do
      let(:mutation_args) { { id: '7', user_ids: [member.to_global_id.to_s] * 2 } }

      it 'sends the user once' do
        client = stub_client

        post_graphql_mutation(mutation, current_user: current_user)

        expect(client).to have_received(:remove_spend_profile_members).with(**client_args)
      end
    end

    context 'when a global ID has a leading zero' do
      let(:mutation_args) { { id: '7', user_ids: ["gid://gitlab/User/0#{member.id}"] } }

      it 'sends the numeric user ID' do
        client = stub_client

        post_graphql_mutation(mutation, current_user: current_user)

        expect(client).to have_received(:remove_spend_profile_members).with(**client_args)
      end
    end

    context 'with more than the maximum number of user IDs' do
      let(:max_user_ids) { Mutations::GitlabSubscriptions::BudgetCaps::SpendProfiles::MembersRemove::MAX_USER_IDS }
      let(:mutation_args) do
        { id: '7', user_ids: Array.new(max_user_ids + 1) { |i| "gid://gitlab/User/#{i + 1}" } }
      end

      it 'returns an error without calling CustomersDot', :aggregate_failures do
        client = stub_client

        post_graphql_mutation(mutation, current_user: current_user)

        expect_graphql_errors_to_include("userIds is too long (maximum is #{max_user_ids})")
        expect(client).not_to have_received(:remove_spend_profile_members)
      end
    end

    context 'with exactly the maximum number of user IDs' do
      let(:max_user_ids) { Mutations::GitlabSubscriptions::BudgetCaps::SpendProfiles::MembersRemove::MAX_USER_IDS }
      let(:user_id_range) { 1..max_user_ids }
      let(:mutation_args) { { id: '7', user_ids: user_id_range.map { |i| "gid://gitlab/User/#{i}" } } }
      let(:client_args) { { id: '7', entity_ids: user_id_range.map(&:to_s) } }

      it 'calls CustomersDot' do
        client = stub_client

        post_graphql_mutation(mutation, current_user: current_user)

        expect(client).to have_received(:remove_spend_profile_members).with(**client_args)
      end
    end

    where(:user_ids, :error) do
      [] | /userIds is too short \(minimum is 1\)/
      nil | /SpendProfileMembersRemoveInput! was provided invalid value for userIds/
    end

    with_them do
      let(:mutation_args) { { id: '7', user_ids: user_ids } }

      it 'returns a validation error without calling CustomersDot' do
        expect(Gitlab::SubscriptionPortal::SubscriptionUsageClient).not_to receive(:new)

        post_graphql_mutation(mutation, current_user: current_user)

        expect_graphql_errors_to_include(error)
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

    it 'returns the removed members' do
      stub_client(namespace_id: org_subscription.gitlab_subscription.namespace.id)

      post_graphql_mutation(mutation, current_user: current_user)

      expect(mutation_response['removedMembers']).to eq([member_json(member)])
    end
  end

  context 'on self-managed', :enable_admin_mode do
    let(:license) { build(:license) }
    let(:current_user) { admin }
    let(:scope_args) { {} }
    let(:mutation) { graphql_mutation(mutation_name, mutation_input, members_fields) }

    before do
      allow(License).to receive_messages(billable_license: license, current: license)
    end

    it 'returns the removed members' do
      stub_client(license_key: license.data, namespace_id: nil)

      post_graphql_mutation(mutation, current_user: current_user)

      expect(mutation_response['removedMembers']).to eq([member_json(member)])
    end
  end
end
