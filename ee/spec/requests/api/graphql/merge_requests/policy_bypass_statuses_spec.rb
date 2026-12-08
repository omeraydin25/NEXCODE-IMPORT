# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Query.project.mergeRequest.policyBypassStatuses', feature_category: :security_policy_management do
  include GraphqlHelpers

  let_it_be(:project) { create(:project, :repository) }
  let_it_be(:user) { create(:user, developer_of: project) }
  let_it_be(:merge_request) { create(:merge_request, source_project: project) }
  let_it_be(:security_policy) { create(:security_policy, linked_projects: [project], bypass_user_ids: [user.id]) }
  let_it_be(:approval_policy_rule) { create(:approval_policy_rule, security_policy: security_policy) }

  let(:query) do
    graphql_query_for(:project, { full_path: project.full_path },
      query_graphql_field(:merge_request, { iid: merge_request.iid.to_s }, 'policyBypassStatuses { id name }'))
  end

  let(:request) { post_graphql(query, token: { personal_access_token: pat }) }
  let(:boundary_object) { project }
  let(:field_data_path) { [:project, :merge_request, :policy_bypass_statuses] }

  before_all do
    create(:approval_merge_request_rule, merge_request: merge_request, approval_policy_rule: approval_policy_rule)
  end

  it_behaves_like 'authorizing granular token permissions for GraphQL',
    [:read_project, :read_merge_request, :read_security_policy]

  it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
    [:read_project, :read_merge_request, :read_security_policy] do
    let(:skipped_data_path) { field_data_path + [0, :name] }
  end

  it_behaves_like 'denying a granular token that only authorizes the parent of a field',
    [:read_project, :read_merge_request] do
    let(:parent_data_path) { [:project, :merge_request] }
  end
end
