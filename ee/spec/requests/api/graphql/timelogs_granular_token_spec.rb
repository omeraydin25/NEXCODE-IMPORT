# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Timelogs of a group-level work item read with a granular token', feature_category: :team_planning do
  include GraphqlHelpers

  let_it_be(:group) { create(:group, :private) }
  let_it_be(:user) { create(:user, reporter_of: group) }
  # `with_reload` (freeze: false) because `Timelog belongs_to :issue, touch: true`.
  let_it_be_with_reload(:work_item) { create(:work_item, :epic, namespace: group) }
  let_it_be(:group_timelog) { create(:timelog, issue: work_item, user: user, time_spent: 1200) }

  before do
    stub_licensed_features(epics: true)
  end

  def post_with_permissions(permissions)
    assignables = Array(permissions).map do |permission|
      ::Authz::PermissionGroups::Assignable.preferred_for_permission(permission).name
    end
    token = create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(group), permissions: assignables)

    post_graphql(query, token: { personal_access_token: token })
  end

  context 'when querying the timelogs of the current user from the root' do
    # Without `project`: it is non-nullable in GraphQL but null for a timelog on a group-level work item.
    let(:query) do
      graphql_query_for(:timelogs, { username: user.username },
        'nodes { timeSpent userPermissions { adminTimelog } }')
    end

    it 'returns the timelog to a token with read_timelog on the group' do
      post_with_permissions(:read_timelog)

      expect(graphql_errors).to be_nil
      expect(graphql_data_at(:timelogs, :nodes)).to contain_exactly(
        a_hash_including('timeSpent' => 1200, 'userPermissions' => be_present)
      )
    end

    it 'does not return the timelog to a token without read_timelog' do
      post_with_permissions(:read_work_item)

      expect(graphql_data_at(:timelogs, :nodes)).to be_blank
    end
  end

  context 'when querying the timelogs of the work item' do
    let(:query) do
      graphql_query_for(:work_item, { id: work_item.to_global_id.to_s },
        'features { timeTracking { timelogs { nodes { timeSpent userPermissions { adminTimelog } } } } }')
    end

    it 'returns the timelog to a token with read_work_item and read_timelog on the group' do
      post_with_permissions([:read_work_item, :read_timelog])

      expect(graphql_errors).to be_nil
      expect(graphql_data_at(:work_item, :features, :time_tracking, :timelogs, :nodes)).to contain_exactly(
        a_hash_including('timeSpent' => 1200, 'userPermissions' => be_present)
      )
    end

    it 'does not return the timelog to a token without read_timelog' do
      post_with_permissions(:read_work_item)

      expect(graphql_data_at(:work_item, :features, :time_tracking)).to be_present
      expect(graphql_data_at(:work_item, :features, :time_tracking, :timelogs, :nodes)).to be_blank
    end
  end
end
