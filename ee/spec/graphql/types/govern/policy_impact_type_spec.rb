# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['GovernPolicyImpact'], feature_category: :security_policy_management do
  specify do
    expect(described_class).to have_graphql_fields(
      :projects_in_scope_count, :violating_count, :compliant_count, :complete, :unavailable_reason,
      :violating_projects
    )
  end
end
