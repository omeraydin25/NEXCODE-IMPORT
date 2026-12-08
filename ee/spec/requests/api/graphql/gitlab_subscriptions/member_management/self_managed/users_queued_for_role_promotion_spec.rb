# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Query.selfManagedUsersQueuedForRolePromotion', feature_category: :seat_cost_management do
  include GraphqlHelpers

  let_it_be(:user) { create(:admin) }
  let_it_be(:license) { create(:license, plan: License::ULTIMATE_PLAN) }
  let_it_be(:member_approval) do
    create(:gitlab_subscription_member_management_member_approval, :for_group_member,
      new_access_level: Gitlab::Access::MAINTAINER)
  end

  let(:boundary_object) { :instance }
  let(:request) { post_graphql(query, token: { personal_access_token: pat }) }
  let(:query) do
    graphql_query_for(:self_managed_users_queued_for_role_promotion, {}, 'nodes { newAccessLevel { integerValue } }')
  end

  before do
    stub_application_setting(enable_member_promotion_management: true)
    allow(License).to receive(:current).and_return(license)
  end

  it_behaves_like 'authorizing granular token permissions for GraphQL', :read_member_approval

  context 'when the token holds read_member_approval' do
    let(:pat) do
      create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(boundary_object),
        permissions: [::Authz::PermissionGroups::Assignable.preferred_for_permission(:read_member_approval).name])
    end

    it 'returns the users queued for role promotion', :aggregate_failures do
      request

      expect_graphql_errors_to_be_empty
      expect(graphql_data_at(:self_managed_users_queued_for_role_promotion, :nodes, :new_access_level,
        :integer_value)).to eq([Gitlab::Access::MAINTAINER])
    end
  end
end
