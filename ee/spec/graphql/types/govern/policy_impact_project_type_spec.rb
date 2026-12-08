# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['GovernPolicyImpactProject'], feature_category: :security_policy_management do
  specify do
    expect(described_class).to have_graphql_fields(:id, :name, :full_path, :web_url, :web_path)
  end
end
