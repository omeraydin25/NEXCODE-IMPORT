# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Querying billableMembersCount for a group', :clean_gitlab_redis_rate_limiting,
  feature_category: :seat_cost_management do
  include GraphqlHelpers
  include GitlabSubscriptions::BilledUsersScanRateLimitHelpers

  let_it_be(:owner) { create(:user) }
  let_it_be(:developer) { create(:user) }
  let_it_be(:group) { create(:group, owners: owner, developers: developer) }
  let_it_be(:subgroup) { create(:group, parent: group) }
  let_it_be(:other_group) { create(:group, owners: owner) }

  let(:current_user) { owner }

  def billable_members_count_query(namespace)
    graphql_query_for(:group, { full_path: namespace.full_path }, 'billableMembersCount')
  end

  def request
    post_graphql(billable_members_count_query(group), current_user: current_user)
  end

  def request_with_second_scope
    post_graphql(billable_members_count_query(other_group), current_user: current_user)
  end

  context 'when enforce_billed_users_scan_rate_limits is disabled' do
    before do
      stub_feature_flags(enforce_billed_users_scan_rate_limits: false)

      exhaust_billed_users_scan_rate_limit(owner, group)
    end

    it 'returns the count over the limit' do
      request

      expect(graphql_errors).to be_nil
      expect(graphql_data_at(:group, :billable_members_count)).to eq(2)
    end
  end

  it_behaves_like 'rate limited endpoint', rate_limit_key: :billed_users_scan_per_minute, graphql: true
  it_behaves_like 'rate limited endpoint', rate_limit_key: :billed_users_scan_per_hour, graphql: true
  it_behaves_like 'rate limited endpoint', rate_limit_key: :billed_users_scan_per_day, graphql: true

  it 'rejects the request over the limit' do
    exhaust_billed_users_scan_rate_limit(owner, group)

    request

    expect(graphql_data_at(:group, :billable_members_count)).to be_nil
    expect_graphql_errors_to_include(_('This endpoint has been requested too many times. Try again later.'))
  end

  it 'includes the rate limit details in the error' do
    exhaust_billed_users_scan_rate_limit(owner, group)

    request

    expect(graphql_errors).to contain_exactly(
      a_hash_including(
        'extensions' => {
          'error_type' => 'rate_limited',
          'limit' => 'billed_users_scan_per_minute',
          'retry_after_seconds' => 60
        }
      )
    )
  end

  context 'with a subgroup' do
    it 'rejects the request when the root namespace is over the limit' do
      exhaust_billed_users_scan_rate_limit(owner, group)

      post_graphql(billable_members_count_query(subgroup), current_user: owner)

      expect(graphql_data_at(:group, :billable_members_count)).to be_nil
      expect_graphql_errors_to_include(_('This endpoint has been requested too many times. Try again later.'))
    end
  end
end
