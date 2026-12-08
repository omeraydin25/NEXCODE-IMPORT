# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Query.ciDedicatedHostedRunnerUsage', :enable_admin_mode, feature_category: :hosted_runners do
  include GraphqlHelpers

  let_it_be(:user) { create(:admin) }
  let_it_be(:usage) do
    create(:ci_hosted_runner_monthly_usage, billing_month: Date.new(2025, 1, 1),
      compute_minutes_used: 120, runner_duration_seconds: 7200)
  end

  let(:query) do
    <<~GRAPHQL
      query {
        ciDedicatedHostedRunnerUsage(grouping: PER_ROOT_NAMESPACE, billingMonth: "2025-01-01") {
          nodes {
            computeMinutes
            rootNamespace {
              __typename
              ... on CiDeletedNamespace { id }
            }
          }
        }
      }
    GRAPHQL
  end

  let(:boundary_object) { :instance }
  let(:request) { post_graphql(query, token: { personal_access_token: pat }) }

  before do
    stub_application_setting(gitlab_dedicated_instance: true)
  end

  it_behaves_like 'authorizing granular token permissions for GraphQL', :read_dedicated_hosted_runner_usage

  context 'when the root namespace of the usage no longer exists' do
    let(:pat) do
      create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(:instance),
        permissions: %w[read_dedicated_hosted_runner_usage])
    end

    it 'returns the deleted namespace to a token that can read the usage', :aggregate_failures do
      namespace_id = usage.root_namespace_id
      Namespace.find(namespace_id).destroy!

      request

      expect(graphql_errors).to be_nil
      expect(graphql_data_at(:ci_dedicated_hosted_runner_usage, :nodes, :root_namespace)).to contain_exactly(
        { '__typename' => 'CiDeletedNamespace', 'id' => "gid://gitlab/Namespace/#{namespace_id}" }
      )
    end
  end
end
