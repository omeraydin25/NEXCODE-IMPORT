# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Artifact Registry version publish attribution', feature_category: :artifact_registry do
  include GraphqlHelpers

  let_it_be(:organization) { create(:organization) }
  let_it_be(:organization_user) { create(:organization_user, organization: organization).user }

  let(:base_url) { 'https://artifact-registry.example.test' }
  let(:token) { 'ar-request-spec-credential' }
  let(:slug) { 'resolved-handle' }
  let(:json_headers) { { 'Content-Type' => 'application/json' } }
  let(:current_user) { organization_user }
  let(:format) { 'maven' }
  let(:package_fragment) { 'ArtifactRegistryMavenPackage' }
  let(:repository_name) { 'maven-releases' }
  let(:package_id) { 'e5f6a7b8-0000-0000-0000-000000000000' }
  let(:repository_url) { "#{base_url}/api/v1/#{slug}/repositories/#{repository_name}" }
  let(:packages_url) { "#{repository_url}/#{format}/packages" }
  let(:versions_url) { "#{packages_url}/#{package_id}/versions" }

  let(:repository_body) do
    {
      'id' => 'a1b2c3d4-0000-0000-0000-000000000000',
      'name' => repository_name,
      'format' => format,
      'kind' => 'hosted',
      'visibility' => 'private',
      'downloads_count' => 0,
      'size_bytes' => 0,
      'settings' => {}
    }
  end

  let(:package_row) { { 'id' => package_id, 'group_id' => 'com.example.tools', 'artifact_id' => 'payment-core' } }
  let(:query) do
    <<~QUERY
      query organizationArtifactRegistryVersionAttribution($id: OrganizationsOrganizationID!, $name: String!) {
        organization(id: $id) {
          artifactRegistryRepository(name: $name) {
            packages(first: 20) {
              nodes {
                __typename
                ... on #{package_fragment} {
                  versions(first: 20) {
                    nodes { id #{attribution_selection} }
                  }
                }
              }
            }
          }
        }
      }
    QUERY
  end

  include_context 'with a resolved Artifact Registry handle'

  before do
    stub_config(artifact_registry: { api_url: base_url })

    allow_next_instance_of(ArtifactRegistry::TokenExchange) do |token_exchange|
      allow(token_exchange).to receive(:token_for).and_return(token)
    end

    stub_repository_read
    stub_packages_list
  end

  def post_query(token: {})
    post_graphql(query, current_user: current_user, token: token,
      variables: { id: organization.to_global_id.to_s, name: repository_name })
  end

  def stub_repository_read
    stub_request(:get, repository_url).to_return(status: 200, body: repository_body.to_json, headers: json_headers)
  end

  def stub_packages_list
    stub_request(:get, packages_url).with(query: { limit: '20' })
      .to_return(status: 200, body: [package_row].to_json, headers: json_headers)
  end

  def stub_attribution_rows(rows)
    body = rows.each_with_index.map do |attribution, i|
      { 'id' => "v#{i}", 'version' => "1.#{i}.0", 'created_at' => '2026-07-03T09:15:00Z' }.merge(attribution)
    end

    stub_request(:get, versions_url).with(query: { limit: '20', sort: 'created_at', order: 'desc' })
      .to_return(status: 200, body: body.to_json, headers: json_headers)
  end

  def attribution_nodes
    graphql_dig_at(graphql_data, :organization, :artifact_registry_repository, :packages, :nodes)
      .first['versions']['nodes']
  end

  it_behaves_like 'Artifact Registry publish attribution'
  it_behaves_like 'Artifact Registry publish attribution page'

  context 'with an npm package' do
    let(:format) { 'npm' }
    let(:repository_name) { 'npm-releases' }
    let(:package_fragment) { 'ArtifactRegistryNpmPackage' }
    let(:package_row) { { 'id' => package_id, 'name' => '@acme/ui', 'scope' => '@acme' } }
    let_it_be(:creator) { create(:user) }
    let_it_be(:project) { create(:project) }
    let(:sha) { 'deadbeefdeadbeefdeadbeefdeadbeefdeadbeef' }
    let(:attribution_selection) { 'createdBy { id } project { fullPath } commitSha commitPath' }
    let(:attribution_rows) do
      [{ 'created_by' => creator.id.to_s, 'project_id' => project.id.to_s, 'git_commit_sha' => sha }]
    end

    before_all do
      project.add_developer(organization_user)
    end

    before do
      stub_attribution_rows(attribution_rows)
    end

    it 'renders the creator, project, and commit fields', :aggregate_failures do
      post_query

      expect(graphql_errors).to be_nil
      expect(attribution_nodes.first['createdBy']['id']).to eq(creator.to_global_id.to_s)
      expect(attribution_nodes.first['project']['fullPath']).to eq(project.full_path)
      expect(attribution_nodes.first['commitSha']).to eq(sha)
      expect(attribution_nodes.first['commitPath']).to eq(project_commit_path(project, sha))
    end
  end
end
