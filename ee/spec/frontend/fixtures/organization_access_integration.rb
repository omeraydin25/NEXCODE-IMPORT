# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Organization access Integration (GraphQL fixtures)', type: :request,
  feature_category: :organization do
  include ApiHelpers
  include GraphqlHelpers
  include JavaScriptFixturesHelpers

  let_it_be(:organization) { create(:organization) }
  let_it_be(:owner) { create(:user, :organization_owner, organization: organization, username: 'ar-owner') }
  let_it_be(:member) { create(:user, organization: organization, username: 'ar-member') }
  let_it_be(:viewer) { create(:user, organization: organization, name: 'Ari Viewer', username: 'ar-viewer') }
  let_it_be(:mapping) { create(:artifact_registry_namespace_mapping, organization: organization) }

  let(:base_url) { 'https://artifact-registry.example.test' }
  let(:service_token) { 'ar-service-credential-value' }
  let(:namespace_id) { mapping.ar_namespace_id }

  base_output_path = 'graphql/organizations/access/integration/'

  before do
    stub_config(artifact_registry: { api_url: base_url })
    allow_next_instance_of(ArtifactRegistry::ServiceCredential) do |credential|
      allow(credential).to receive(:token).and_return(service_token)
    end
    stub_request(:get, "#{base_url}/api/gitlab/v1/namespaces/#{namespace_id}")
      .to_return(status: 200, headers: { 'Content-Type' => 'application/json' }, body: {
        id: namespace_id, slug: 'acme', platform: 'gitlab', entity_type: 'group', entity_id: '42',
        status: 'active', created_at: '2026-07-01T10:00:00Z'
      }.to_json)
  end

  def query(file)
    get_graphql_query_as_string("organizations/access/graphql/queries/#{file}", ee: true)
  end

  def assignment(user, role)
    ::Gitlab::Iam::Relationships::V1::Relationship.new(
      subject: ::Gitlab::Iam::Relationships::V1::Subject.new(
        identity: ::Gitlab::Iam::Relationships::V1::Identity.new(local_id: user.id.to_s)
      ),
      object: ::Gitlab::Iam::Relationships::V1::Object.new(id: namespace_id),
      kind: :KIND_ASSIGNMENT,
      role: ::Gitlab::Iam::Relationships::V1::Role.new(id: ArtifactRegistry::Roles.uuid_for(role))
    )
  end

  # @note IAM is not available in fixtures, so the lookup returns the viewer and the current user.
  def stub_role_assignments(current_user)
    assignments = [assignment(viewer, :artifact_viewer), assignment(current_user, :artifact_manager)]

    allow_next_instance_of(::ArtifactRegistry::LookupRoleAssignmentsService) do |service|
      allow(service).to receive(:execute).and_return(
        ServiceResponse.success(payload: { role_assignments: assignments, next_page_token: '' })
      )
    end
  end

  def permissions_by_username
    graphql_data_at(:artifact_registry_role_assignments, :nodes)
      .to_h { |node| [node.dig('assignee', 'username'), node['userPermissions'].except('__typename')] }
  end

  it "#{base_output_path}get_organization_artifact_registry.query.graphql.json", :aggregate_failures do
    post_graphql(query('get_organization_artifact_registry.query.graphql'),
      current_user: owner, variables: { organizationId: organization.to_global_id.to_s })

    expect_graphql_errors_to_be_empty
    expect(graphql_data_at(:organization, :artifact_registry, :id)).to eq(namespace_id)
  end

  # An owner passes the Artifact Registry access manager check without IAM.
  it "#{base_output_path}get_resource_members.query.graphql.json", :aggregate_failures do
    stub_role_assignments(owner)

    post_graphql(query('get_resource_members.query.graphql'),
      current_user: owner, variables: { resourceId: namespace_id, roles: [], first: 100 })

    expect_graphql_errors_to_be_empty
    expect(permissions_by_username).to eq(
      'ar-viewer' => { 'updateRole' => true, 'removeMember' => true, 'leave' => false },
      'ar-owner' => { 'updateRole' => true, 'removeMember' => false, 'leave' => true }
    )
  end

  it "#{base_output_path}get_resource_members_cannot_manage.query.graphql.json", :aggregate_failures do
    stub_role_assignments(member)

    post_graphql(query('get_resource_members.query.graphql'),
      current_user: member, variables: { resourceId: namespace_id, roles: [], first: 100 })

    expect_graphql_errors_to_be_empty
    expect(permissions_by_username).to eq(
      'ar-viewer' => { 'updateRole' => false, 'removeMember' => false, 'leave' => false },
      'ar-member' => { 'updateRole' => false, 'removeMember' => false, 'leave' => true }
    )
  end
end
