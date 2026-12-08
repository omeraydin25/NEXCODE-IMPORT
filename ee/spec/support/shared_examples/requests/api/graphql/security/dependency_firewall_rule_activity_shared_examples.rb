# frozen_string_literal: true

# Expects `container` (the group or project queried) and a non-admin `current_user`. Keep every policy
# project readable and under the container's root group: one under another root adds a constant lookup
# of that root's granular token enforcement.
RSpec.shared_examples 'loading the security policy projects of all rule sources at once' do |container_type|
  def rule_activity_query(container_type, policy_project_field = nil)
    fields = "policyName source { ... on GroupSecurityPolicySource { namespace { id #{policy_project_field} } } " \
      "... on ProjectSecurityPolicySource { project { id name #{policy_project_field} } } }"

    graphql_query_for(
      container_type, { full_path: container.full_path },
      query_graphql_field(:dependency_firewall_rule_activity, {}, fields)
    )
  end

  it 'adds no queries per policy configuration for the security policy projects' do
    query = rule_activity_query(container_type, 'securityPolicyProject { fullPath }')
    post_graphql(query, current_user: current_user) # warm-up
    without_policy_projects = ActiveRecord::QueryRecorder.new do
      post_graphql(rule_activity_query(container_type), current_user: current_user)
    end

    expect { post_graphql(query, current_user: current_user) }.not_to exceed_query_limit(without_policy_projects)
  end
end
