# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Organization groups plan', :saas, feature_category: :subscription_management do
  include GraphqlHelpers

  let_it_be(:organization) { create(:organization) }
  let_it_be(:user) { create(:organization_owner, organization: organization).user }

  let(:query) do
    graphql_query_for(
      :organization,
      { id: organization.to_global_id.to_s },
      'groups(topLevelOnly: true) { nodes { id plan { title isPaid } } }'
    )
  end

  def create_group_with_plan(plan)
    create(:group_with_plan, plan: plan, organization: organization).tap { |group| group.add_owner(user) }
  end

  before do
    stub_ee_application_setting(should_check_namespace_plan: true)
  end

  it 'returns the plan of each top-level group' do
    create_group_with_plan(:ultimate_plan)
    create_group_with_plan(:premium_plan)

    post_graphql(query, current_user: user)

    expect(graphql_data_at(:organization, :groups, :nodes, :plan, :title))
      .to contain_exactly('Ultimate', 'Premium')
  end

  it 'does not run additional queries per group', :aggregate_failures do
    create_group_with_plan(:ultimate_plan)
    post_graphql(query, current_user: user)

    control = ActiveRecord::QueryRecorder.new(skip_cached: false) { post_graphql(query, current_user: user) }

    create_group_with_plan(:premium_plan)
    create_group_with_plan(:free_plan)

    expect { post_graphql(query, current_user: user) }.not_to exceed_all_query_limit(control)
    expect(graphql_data_at(:organization, :groups, :nodes)).to have_attributes(size: 3)
  end
end
