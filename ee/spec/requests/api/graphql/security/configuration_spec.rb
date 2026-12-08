# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Querying the security configuration of a project', feature_category: :security_asset_inventories do
  include GraphqlHelpers

  let_it_be(:project) { create(:project, :repository) }
  let_it_be(:user) { create(:user, developer_of: project) }

  let(:fields) do
    <<~FIELDS
      autoDevopsEnabled
      features {
        type
        securityFeatures {
          name
          secondary { name }
        }
      }
    FIELDS
  end

  let(:query) do
    graphql_query_for(:security_configuration, { project_id: project.to_global_id.to_s }, fields)
  end

  let(:boundary_object) { project }
  let(:request) { post_graphql(query, token: { personal_access_token: pat }) }

  it_behaves_like 'authorizing granular token permissions for GraphQL', :read_security_setting

  it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
    :read_security_setting do
    let(:skipped_data_path) { %i[security_configuration features type] }
  end

  it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
    :read_security_setting do
    let(:skipped_data_path) { %i[security_configuration features security_features name] }
  end

  it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
    :read_security_setting do
    let(:skipped_data_path) { %i[security_configuration features security_features secondary name] }
  end

  context 'when a granular token only authorizes the project' do
    let(:query) do
      <<~GQL
        query {
          project(fullPath: "#{project.full_path}") { id }
          securityConfiguration(projectId: "#{project.to_global_id}") { autoDevopsEnabled }
        }
      GQL
    end

    it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_project do
      let(:parent_data_path) { %i[project] }
      let(:field_data_path) { %i[security_configuration] }
    end
  end

  context 'with read_security_setting' do
    let(:pat) do
      create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(project),
        permissions: [::Authz::PermissionGroups::Assignable.preferred_for_permission(:read_security_setting).name])
    end

    it 'returns the secondary feature of DAST', :aggregate_failures do
      request

      expect_graphql_errors_to_be_empty
      expect(graphql_data_at(:security_configuration, :features, :security_features, :secondary, :name))
        .to include('DAST profiles')
    end
  end
end
