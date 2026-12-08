# frozen_string_literal: true

RSpec.shared_examples 'graphql pending members approval list spec' do |parent_permission|
  include GraphqlHelpers

  let_it_be(:member_approvals, freeze: false) do
    [
      create(:gitlab_subscription_member_management_member_approval, member_namespace: members.first.member_namespace,
        member: members.first),
      create(:gitlab_subscription_member_management_member_approval, member_namespace: members.second.member_namespace,
        member: members.second)
    ]
  end

  let_it_be(:current_user, freeze: false) { create(:user) }
  let_it_be(:ultimate, freeze: false) { create(:license, plan: License::ULTIMATE_PLAN) }
  let(:query) do
    graphql_query_for(
      parent_key,
      { 'fullPath' => parent.full_path },
      "pendingMemberApprovals {
        count
        edges {
          node {
            user { username }
            member {
              __typename
              accessLevel { integerValue }
            }
            newAccessLevel { integerValue }
            oldAccessLevel { integerValue }
            status
            memberRoleId
          }
        }
      }"
    )
  end

  subject(:result) { GitlabSchema.execute(query, context: { current_user: current_user }).as_json }

  before do
    allow(License).to receive(:current).and_return(ultimate)
    stub_application_setting(enable_member_promotion_management: true)
  end

  context 'when user has permissions to query' do
    before do
      parent.add_owner(current_user)
    end

    it 'returns valid count' do
      expect(result.dig('data', parent_key, 'pendingMemberApprovals', 'count')).to eq(2)
    end

    it 'returns all member_approvals', :aggregate_failures do
      returned_pending_approvals = result.dig('data', parent_key, 'pendingMemberApprovals', 'edges')

      expect(returned_pending_approvals).to be_present
      expect(returned_pending_approvals.count).to eq(2)

      usernames = returned_pending_approvals.map { |edge| edge.dig("node", "user", "username") }
      expect(usernames).to match_array(member_approvals.map { |approval| approval.user.username })

      approval = returned_pending_approvals.first['node']
      expect(approval.keys).to match_array(%w[user member newAccessLevel oldAccessLevel status memberRoleId])
      expect(approval["member"]["__typename"]).to eq("#{parent_key.capitalize}Member")
      expect(approval["member"]["accessLevel"]["integerValue"]).to eq(Gitlab::Access::GUEST)
      expect(approval["newAccessLevel"]["integerValue"]).to eq(Gitlab::Access::DEVELOPER)
      expect(approval["oldAccessLevel"]["integerValue"]).to eq(Gitlab::Access::GUEST)
      expect(approval["status"]).to eq("pending")
      expect(approval["member_role_id"]).to be_nil
    end
  end

  context 'when user does not have permission to query' do
    before do
      parent.add_developer(current_user)
    end

    it 'returns valid count' do
      expect(result.dig('data', parent_key, 'pendingMemberApprovals')).to be_nil
    end
  end

  context 'with a granular token' do
    let(:user) { create(:user, owner_of: parent) }
    let(:boundary_object) { parent }
    let(:request) { post_graphql(granular_query, token: { personal_access_token: pat }) }
    let(:granular_query) do
      graphql_query_for(parent_key, { 'fullPath' => parent.full_path }, 'pendingMemberApprovals { nodes { status } }')
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL', [parent_permission, :read_member_approval]

    it_behaves_like 'denying a granular token that only authorizes the parent of a field', parent_permission do
      let(:parent_data_path) { [parent_key] }
      let(:field_data_path) { [parent_key, :pending_member_approvals] }
    end

    context 'when the token can read member approvals' do
      let(:pat) do
        create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(boundary_object),
          permissions: [parent_permission, :read_member_approval].map do |permission|
            ::Authz::PermissionGroups::Assignable.preferred_for_permission(permission).name
          end)
      end

      it 'returns the pending member approvals', :aggregate_failures do
        request

        expect_graphql_errors_to_be_empty
        expect(graphql_data_at(parent_key, :pending_member_approvals, :nodes, :status))
          .to match_array(member_approvals.map(&:status))
      end
    end
  end
end
