# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Querying the security attributes of a project', feature_category: :security_asset_inventories do
  include GraphqlHelpers

  let_it_be(:group) { create(:group) }
  let_it_be(:project) { create(:project, group: group) }
  let_it_be(:user) { create(:user, developer_of: project) }
  let_it_be(:category) { create(:security_category, namespace: group, name: 'Business impact') }
  let_it_be(:attribute) do
    create(:security_attribute, security_category: category, namespace: group, name: 'Critical')
  end

  let(:query) do
    graphql_query_for(:project, { full_path: project.full_path },
      'securityAttributes { nodes { id name securityCategory { id } } }')
  end

  let(:boundary_object) { project }
  let(:request) { post_graphql(query, token: { personal_access_token: pat }) }

  before_all do
    create(:project_to_security_attribute, project: project, security_attribute: attribute)
  end

  before do
    stub_licensed_features(security_attributes: true)
  end

  it_behaves_like 'authorizing granular token permissions for GraphQL', :read_project,
    additional_boundaries: { group: :read_security_attribute }

  it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_project do
    let(:parent_data_path) { %i[project] }
    let(:field_data_path) { %i[project security_attributes] }
  end

  context 'with read_project on the project and read_security_attribute on the group' do
    let(:assignable) { ::Authz::PermissionGroups::Assignable }
    let(:pat) do
      create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(project),
        permissions: [assignable.preferred_for_permission(:read_project).name],
        additional_scopes: [{
          boundary: ::Authz::Boundary.for(group),
          permissions: [assignable.preferred_for_permission(:read_security_attribute).name]
        }])
    end

    it 'returns the attributes of the project and their category', :aggregate_failures do
      request

      expect_graphql_errors_to_be_empty
      expect(graphql_data_at(:project, :security_attributes, :nodes, :id)).to contain_exactly(attribute.to_gid.to_s)
      expect(graphql_data_at(:project, :security_attributes, :nodes, :security_category, :id))
        .to contain_exactly(category.to_gid.to_s)
    end

    it 'avoids N+1 queries' do
      control = ActiveRecord::QueryRecorder.new { request }

      create(:project_to_security_attribute, project: project,
        security_attribute: create(:security_attribute, security_category: category, namespace: group, name: 'High'))

      expect { post_graphql(query, token: { personal_access_token: pat }) }.not_to exceed_query_limit(control)
    end
  end
end
