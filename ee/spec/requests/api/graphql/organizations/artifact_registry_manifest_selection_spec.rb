# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Artifact Registry manifest selection', feature_category: :artifact_registry do
  include GraphqlHelpers
  using RSpec::Parameterized::TableSyntax

  let_it_be(:organization) { create(:organization) }
  let_it_be(:organization_user) { create(:organization_user, organization: organization).user }

  let(:base_url) { 'https://artifact-registry.example.test' }
  let(:token) { 'ar-request-spec-credential' }
  let(:slug) { 'resolved-handle' }
  let(:json_headers) { { 'Content-Type' => 'application/json' } }

  let(:format) { 'docker' }
  let(:repository_name) { 'container-images' }
  let(:image_id) { 'e5f6a7b8-0000-0000-0000-000000000000' }
  let(:repository_url) { "#{base_url}/api/v1/#{slug}/repositories/#{repository_name}" }
  let(:image_url) { "#{repository_url}/#{format}/images/#{image_id}" }
  let(:manifests_url) { "#{image_url}/manifests" }
  let(:list_query) { { 'sort' => 'created_at', 'order' => 'desc', 'include_referrers' => 'false' } }

  let(:repository_body) do
    { 'id' => 'a1b2c3d4-0000-0000-0000-000000000000', 'name' => repository_name, 'format' => format,
      'kind' => 'hosted', 'visibility' => 'private', 'settings' => {} }
  end

  let(:selection_arguments) { '' }

  let(:query) do
    <<~QUERY
      query($id: OrganizationsOrganizationID!, $name: String!, $imageId: ID!) {
        organization(id: $id) {
          artifactRegistryRepository(name: $name) {
            image(id: $imageId) {
              manifestSelection#{selection_arguments} { nodes { digest createdAt parentsPreview } hasMore }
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

    stub_request(:get, repository_url).to_return(status: 200, body: repository_body.to_json, headers: json_headers)
    stub_request(:get, image_url)
      .to_return(status: 200, body: { 'id' => image_id, 'name' => 'api-gateway' }.to_json, headers: json_headers)
  end

  subject(:post_query) do
    post_graphql(query, current_user: organization_user,
      variables: { id: organization.to_global_id.to_s, name: repository_name, imageId: image_id })
  end

  def manifest_row(index, created_at: '2026-07-03T09:15:00Z', parents_preview: [])
    { 'id' => Kernel.format('%08d-0000-4000-8000-000000000000', index),
      'digest' => Kernel.format('sha256:%064x', index),
      'media_type' => 'application/vnd.oci.image.manifest.v1+json', 'size' => 2048,
      'created_at' => created_at, 'parents_preview' => parents_preview }
  end

  # @note Stubs the list as Artifact Registry pages it: each page's Link header names the next cursor.
  # @return [Array<WebMock::RequestStub>] one stub per page, in read order
  def stub_manifest_pages(rows, query: list_query)
    pages = rows.each_slice(100).to_a

    pages.each_with_index.map do |page_rows, index|
      page_query = query.merge('limit' => '100')
      page_query['cursor'] = "cursor-#{index}" if index > 0
      headers = json_headers
      if index + 1 < pages.size
        headers = headers.merge('Link' => %(<#{manifests_url}?cursor=cursor-#{index + 1}>; rel="next"))
      end

      stub_request(:get, manifests_url).with(query: page_query)
        .to_return(status: 200, body: page_rows.to_json, headers: headers)
    end
  end

  def selection
    graphql_dig_at(graphql_data, :organization, :artifact_registry_repository, :image, :manifest_selection)
  end

  # The 1,000-row cap and the Link reader are covered in the client spec
  # (ee/spec/lib/artifact_registry/client_spec.rb, #manifests_selection); this pins the field end to end.
  it 'reads 100 rows a request, following the cursors, until the list ends', :aggregate_failures do
    pages = stub_manifest_pages(Array.new(250) { |index| manifest_row(index) })

    post_query

    expect(graphql_errors).to be_nil
    expect(selection['nodes'].size).to eq(250)
    expect(selection['hasMore']).to be(false)
    expect(pages).to all(have_been_requested.once)
  end

  it 'carries each manifest parentsPreview, null when Artifact Registry omits it', :aggregate_failures do
    parent = Kernel.format('sha256:%064x', 9)
    stub_manifest_pages([manifest_row(0, parents_preview: [parent]), manifest_row(1).except('parents_preview')])

    post_query

    expect(selection['nodes'].pluck('parentsPreview')).to eq([[parent], nil])
  end

  context 'with filters, referrers and a sort' do
    let(:selection_arguments) do
      '(sort: CREATED_AT_ASC, includeReferrers: true, ' \
        'createdAfter: "2026-07-01T00:00:00.250Z", createdBefore: "2026-07-31T23:59:59Z")'
    end

    let(:filtered_query) do
      { 'sort' => 'created_at', 'order' => 'asc', 'include_referrers' => 'true',
        'created_after' => '2026-07-01T00:00:00.250000Z', 'created_before' => '2026-07-31T23:59:59.000000Z' }
    end

    it 'forwards them on every read', :aggregate_failures do
      pages = stub_manifest_pages(Array.new(120) { |index| manifest_row(index) }, query: filtered_query)

      post_query

      expect(graphql_errors).to be_nil
      expect(pages).to all(have_been_requested.once)
    end

    it 'fails the field rather than select a row outside the dates', :aggregate_failures do
      rows = Array.new(120) { |index| manifest_row(index) }
      rows[110] = manifest_row(110, created_at: '2026-06-30T23:59:59Z')
      stub_manifest_pages(rows, query: filtered_query)

      post_query

      expect(selection).to be_nil
      expect(graphql_errors).to contain_exactly(
        a_hash_including('message' => 'The Artifact Registry service is unavailable.')
      )
    end

    it "keeps rows stamped in each bound's own second, fractional or not", :aggregate_failures do
      rows = [manifest_row(0, created_at: '2026-07-01T00:00:00Z'), manifest_row(1, created_at: '2026-07-31T23:59:59Z')]
      stub_manifest_pages(rows, query: filtered_query)

      post_query

      expect(graphql_errors).to be_nil
      expect(selection['nodes'].size).to eq(2)
    end
  end

  context 'when Artifact Registry refuses or loses the read' do
    where(:case_name, :status, :code, :resolves_null) do
      '401'                                  | 401 | 'unauthorized'        | true
      '403 with no reason code'              | 403 | 'forbidden'           | true
      '404'                                  | 404 | 'not_found'           | true
      '403 carrying a namespace reason code' | 403 | 'namespace_suspended' | false
      '500'                                  | 500 | 'internal'            | false
    end

    with_them do
      it 'resolves null, raising only on a failure that is not a refusal or a miss', :aggregate_failures do
        stub_request(:get, manifests_url).with(query: hash_including('limit' => '100'))
          .to_return(status: status, headers: json_headers,
            body: { error: { code: code, message: 'refused', request_id: 'req-envelope-id' } }.to_json)

        post_query

        expect(selection).to be_nil
        expect(graphql_errors.nil?).to be(resolves_null)
      end
    end
  end

  context 'when the operation selects the field twice' do
    let(:query) do
      <<~QUERY
        query($id: OrganizationsOrganizationID!, $name: String!, $imageId: ID!) {
          organization(id: $id) {
            artifactRegistryRepository(name: $name) {
              image(id: $imageId) {
                first: manifestSelection { hasMore }
                second: manifestSelection(includeReferrers: true) { hasMore }
              }
            }
          }
        }
      QUERY
    end

    it 'raises on the second resolution, after one list read', :aggregate_failures do
      list = stub_request(:get, manifests_url).with(query: hash_including('limit' => '100'))
        .to_return(status: 200, body: [manifest_row(1)].to_json, headers: json_headers)

      post_query

      expect(graphql_errors).to include(a_hash_including(
        'message' => 'A version or manifest selection can be requested only once per HTTP request.'
      ))
      expect(list).to have_been_requested.once
    end
  end

  context 'when the shared flag is off' do
    before do
      stub_feature_flags(artifact_registry_ui: false)
    end

    it 'resolves null with no error and no list read', :aggregate_failures do
      post_query

      expect(selection).to be_nil
      expect(graphql_errors).to be_nil
      expect(a_request(:get, manifests_url).with(query: hash_including({}))).not_to have_been_made
    end
  end
end
