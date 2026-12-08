# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'getting project flow metrics', feature_category: :value_stream_management do
  include GraphqlHelpers

  let_it_be(:group) { create(:group) }
  let_it_be(:project1) { create(:project, :repository, group: group) }
  # This is done so we can use the same count expectations in the shared examples and
  # reuse the shared example for the group-level test.
  let_it_be(:project2) { project1 }
  let_it_be(:production_environment1) { create(:environment, :production, project: project1) }
  let_it_be(:production_environment2) { production_environment1 }
  let_it_be(:current_user) { create(:user, maintainer_of: project1) }

  let(:full_path) { project1.full_path }
  let(:context) { :project }

  it_behaves_like 'value stream analytics flow metrics issueCount examples'

  it_behaves_like 'value stream analytics flow metrics deploymentCount examples'

  describe 'granular token authorization' do
    let(:user) { current_user }
    let(:boundary_object) { project1 }
    let(:request) { post_graphql(query, token: { personal_access_token: pat }) }
    let(:query) do
      <<~QUERY
        query {
          project(fullPath: "#{full_path}") {
            flowMetrics {
              issueCount(from: "#{20.days.ago.iso8601}", to: "#{10.days.ago.iso8601}") { value identifier }
            }
          }
        }
      QUERY
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL', [:read_cycle_analytics, :read_project]

    it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_project do
      let(:parent_data_path) { %i[project] }
      let(:field_data_path) { %i[project flow_metrics] }
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      [:read_cycle_analytics, :read_project] do
      let(:skipped_data_path) { %i[project flow_metrics issue_count identifier] }
    end
  end
end
