# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Artifact Registry manifest publish attribution', feature_category: :artifact_registry do
  include GraphqlHelpers

  let_it_be(:organization) { create(:organization) }
  let_it_be(:organization_user) { create(:organization_user, organization: organization).user }

  let(:base_url) { 'https://artifact-registry.example.test' }
  let(:slug) { 'resolved-handle' }
  let(:json_headers) { { 'Content-Type' => 'application/json' } }
  let(:repository_name) { 'container-images' }
  let(:image_id) { 'e5f6a7b8-0000-0000-0000-000000000000' }
  let(:digest) { 'sha256:aaaa' }
  let(:repository_url) { "#{base_url}/api/v1/#{slug}/repositories/#{repository_name}" }
  let(:query) do
    case surface
    when :list
      <<~QUERY
        query($id: OrganizationsOrganizationID!, $name: String!) {
          organization(id: $id) {
            artifactRegistryRepository(name: $name) {
              images(first: 20) {
                nodes { manifests(first: 20) { nodes { digest #{attribution_selection} } } }
              }
            }
          }
        }
      QUERY
    when :detail
      <<~QUERY
        query($id: OrganizationsOrganizationID!, $name: String!) {
          organization(id: $id) {
            artifactRegistryRepository(name: $name) {
              manifest(artifactId: "#{image_id}", digest: "#{digest}") { digest #{attribution_selection} }
            }
          }
        }
      QUERY
    when :referrers
      <<~QUERY
        query($id: OrganizationsOrganizationID!, $name: String!) {
          organization(id: $id) {
            artifactRegistryRepository(name: $name) {
              manifest(artifactId: "#{image_id}", digest: "#{digest}") {
                referrers(first: 20) { nodes { digest #{attribution_selection} } }
              }
            }
          }
        }
      QUERY
    end
  end

  include_context 'with a resolved Artifact Registry handle'

  before do
    stub_config(artifact_registry: { api_url: base_url })

    allow_next_instance_of(ArtifactRegistry::TokenExchange) do |token_exchange|
      allow(token_exchange).to receive(:token_for).and_return('ar-request-spec-credential')
    end

    stub_request(:get, repository_url).to_return(status: 200, headers: json_headers, body: {
      'id' => 'a1b2c3d4-0000-0000-0000-000000000000', 'name' => repository_name, 'format' => 'docker',
      'kind' => 'hosted', 'visibility' => 'private', 'settings' => {}
    }.to_json)
    stub_request(:get, images_url).with(query: { limit: '20' })
      .to_return(status: 200, body: [{ 'id' => image_id, 'name' => 'api-gateway' }].to_json, headers: json_headers)
  end

  def images_url
    "#{repository_url}/docker/images"
  end

  def manifest_url
    "#{images_url}/#{image_id}/manifests/#{ERB::Util.url_encode(digest)}"
  end

  def stub_attribution_rows(rows)
    body = rows.each_with_index.map do |attribution, i|
      {
        'id' => "m#{i}",
        'digest' => "sha256:#{i}",
        'media_type' => 'application/vnd.oci.image.manifest.v1+json',
        'size' => 2048,
        'created_at' => '2026-07-03T09:15:00Z'
      }.merge(attribution)
    end

    stub_request(:get, "#{images_url}/#{image_id}/manifests")
      .with(query: { limit: '20', sort: 'created_at', order: 'desc', include_referrers: 'false' })
      .to_return(status: 200, body: body.to_json, headers: json_headers)
    stub_request(:get, manifest_url)
      .to_return(status: 200, body: body.first.merge('digest' => digest).to_json, headers: json_headers)
    stub_request(:get, "#{manifest_url}/referrers").with(query: { limit: '20' })
      .to_return(status: 200, body: body.to_json, headers: json_headers)
  end

  def post_query(token: {})
    post_graphql(query, current_user: organization_user, token: token,
      variables: { id: organization.to_global_id.to_s, name: repository_name })
  end

  def attribution_nodes
    repository = graphql_dig_at(graphql_data, :organization, :artifact_registry_repository)

    case surface
    when :list then repository['images']['nodes'].first['manifests']['nodes']
    when :detail then [repository['manifest']]
    when :referrers then repository['manifest']['referrers']['nodes']
    end
  end

  context 'on the manifest list' do
    let(:surface) { :list }

    it_behaves_like 'Artifact Registry publish attribution'
    it_behaves_like 'Artifact Registry publish attribution page'
  end

  context 'on the manifest detail' do
    let(:surface) { :detail }

    it_behaves_like 'Artifact Registry publish attribution'
  end

  context 'on the referrers list' do
    let(:surface) { :referrers }

    it_behaves_like 'Artifact Registry publish attribution'
    it_behaves_like 'Artifact Registry publish attribution page'
  end
end
