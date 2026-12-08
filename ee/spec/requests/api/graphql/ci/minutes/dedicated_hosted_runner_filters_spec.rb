# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Query.ciDedicatedHostedRunnerFilters', :enable_admin_mode, feature_category: :hosted_runners do
  include GraphqlHelpers

  let_it_be(:user) { create(:admin) }
  let_it_be_with_refind(:deleted_runner) { create(:ci_runner) }
  let_it_be(:usage) do
    create(:ci_hosted_runner_monthly_usage, runner: deleted_runner, billing_month: Date.new(2025, 1, 1))
  end

  let(:query) { graphql_query_for(:ci_dedicated_hosted_runner_filters, {}, 'years deletedRunners { nodes { id } }') }
  let(:boundary_object) { :instance }
  let(:request) { post_graphql(query, token: { personal_access_token: pat }) }

  before do
    stub_application_setting(gitlab_dedicated_instance: true)
    deleted_runner.destroy!
  end

  it_behaves_like 'authorizing granular token permissions for GraphQL', :read_dedicated_hosted_runner_usage

  it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
    :read_dedicated_hosted_runner_usage do
    let(:skipped_data_path) { %i[ci_dedicated_hosted_runner_filters deleted_runners nodes] }
  end
end
