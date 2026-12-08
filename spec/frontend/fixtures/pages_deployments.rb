# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Pages deployments (JavaScript fixtures)', feature_category: :pages do
  include ApiHelpers
  include JavaScriptFixturesHelpers
  include GraphqlHelpers

  let_it_be(:user) { create(:user) }
  # Both deployment queries resolve `project(fullPath:)`, so all fixtures share one project id.
  let_it_be(:project, freeze: false) { create(:project, maintainers: user) }

  describe GraphQL::Query, type: :request do
    query_path = 'gitlab_pages/queries/get_project_pages_deployments.graphql'

    def post_deployments_query(query_path, versioned:)
      post_graphql(
        get_graphql_query_as_string(query_path),
        current_user: user,
        variables: { fullPath: project.full_path, first: 10, active: true, versioned: versioned }
      )
    end

    context 'with two active primary deployments and an active parallel deployment' do
      before do
        create(:pages_deployment, project: project, created_at: 1.hour.ago)
        create(:pages_deployment, project: project)
        create(:pages_deployment, project: project, path_prefix: 'mr-1', expires_at: 1.day.from_now)
      end

      it "graphql/#{query_path}.primary.json" do
        post_deployments_query(query_path, versioned: false)

        expect_graphql_errors_to_be_empty
      end

      it "graphql/#{query_path}.parallel.json" do
        post_deployments_query(query_path, versioned: true)

        expect_graphql_errors_to_be_empty
      end
    end

    context 'with a stopped primary deployment and an active parallel deployment' do
      before do
        create(:pages_deployment, project: project, deleted_at: 1.hour.ago)
        create(:pages_deployment, project: project, path_prefix: 'mr-1', expires_at: 1.day.from_now)
      end

      it "graphql/#{query_path}.primary_empty.json" do
        post_deployments_query(query_path, versioned: false)

        expect_graphql_errors_to_be_empty
      end
    end
  end
end
