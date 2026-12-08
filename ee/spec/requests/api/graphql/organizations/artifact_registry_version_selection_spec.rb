# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Artifact Registry version selection', feature_category: :artifact_registry do
  include GraphqlHelpers
  using RSpec::Parameterized::TableSyntax

  let_it_be(:organization) { create(:organization) }
  let_it_be(:organization_user) { create(:organization_user, organization: organization).user }

  let(:base_url) { 'https://artifact-registry.example.test' }
  let(:token) { 'ar-request-spec-credential' }
  let(:slug) { 'resolved-handle' }
  let(:json_headers) { { 'Content-Type' => 'application/json' } }

  let(:format) { 'maven' }
  let(:repository_name) { 'maven-releases' }
  let(:package_id) { 'e5f6a7b8-0000-0000-0000-000000000000' }
  let(:repository_url) { "#{base_url}/api/v1/#{slug}/repositories/#{repository_name}" }
  let(:package_url) { "#{repository_url}/#{format}/packages/#{package_id}" }
  let(:versions_url) { "#{package_url}/versions" }
  let(:sort_query) { { 'sort' => 'created_at', 'order' => 'desc' } }

  let(:repository_body) do
    { 'id' => 'a1b2c3d4-0000-0000-0000-000000000000', 'name' => repository_name, 'format' => format,
      'kind' => 'hosted', 'visibility' => 'private', 'settings' => {} }
  end

  let(:package_body) { { 'id' => package_id, 'group_id' => 'com.example.tools', 'artifact_id' => 'payment-core' } }

  let(:selection_fields) { 'nodes { id version createdAt } hasMore' }
  let(:selection_arguments) { '' }

  let(:query) do
    <<~QUERY
      query($id: OrganizationsOrganizationID!, $name: String!, $packageId: ID!) {
        organization(id: $id) {
          artifactRegistryRepository(name: $name) {
            package(id: $packageId) {
              ... on ArtifactRegistryMavenPackageDetails {
                versionSelection#{selection_arguments} { #{selection_fields} }
              }
              ... on ArtifactRegistryNpmPackageDetails {
                versionSelection#{selection_arguments} { #{selection_fields} }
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

    stub_request(:get, repository_url).to_return(status: 200, body: repository_body.to_json, headers: json_headers)
    stub_request(:get, package_url).to_return(status: 200, body: package_body.to_json, headers: json_headers)
  end

  subject(:post_query) do
    post_graphql(query, current_user: organization_user,
      variables: { id: organization.to_global_id.to_s, name: repository_name, packageId: package_id })
  end

  def version_row(index, created_at: '2026-07-03T09:15:00Z', version: "1.0.#{index}")
    { 'id' => Kernel.format('%08d-0000-4000-8000-000000000000', index), 'version' => version,
      'created_at' => created_at }
  end

  # @note Stubs the list as Artifact Registry pages it: each page's Link header names the next cursor.
  # @return [Array<WebMock::RequestStub>] one stub per page, in read order
  def stub_version_pages(rows, filters: {}, per_page: 100)
    pages = rows.each_slice(per_page).to_a

    pages.each_with_index.map do |page_rows, index|
      query = sort_query.merge(filters).merge('limit' => per_page.to_s)
      query['cursor'] = "cursor-#{index}" if index > 0
      headers = json_headers
      if index + 1 < pages.size
        headers = headers.merge('Link' => %(<#{versions_url}?cursor=cursor-#{index + 1}>; rel="next"))
      end

      stub_request(:get, versions_url).with(query: query)
        .to_return(status: 200, body: page_rows.to_json, headers: headers)
    end
  end

  def error_envelope(code:)
    { error: { code: code, message: 'refused', request_id: 'req-envelope-id' } }.to_json
  end

  def selection
    graphql_dig_at(graphql_data, :organization, :artifact_registry_repository, :package, :version_selection)
  end

  # The 1,000-row cap, oversized pages and the Link reader are covered in the client spec
  # (ee/spec/lib/artifact_registry/client_spec.rb, #versions_selection); this pins the field end to end.
  shared_examples 'reading the selection a page at a time' do
    it 'reads 100 rows a request, following the cursors, until the list ends', :aggregate_failures do
      pages = stub_version_pages(Array.new(250) { |index| version_row(index) })

      post_query

      expect(graphql_errors).to be_nil
      expect(selection['nodes'].size).to eq(250)
      expect(selection['hasMore']).to be(false)
      expect(pages).to all(have_been_requested.once)
    end

    it 'returns the rows in the order the list holds them' do
      stub_version_pages(Array.new(150) { |index| version_row(index) })

      post_query

      expect(selection['nodes'].pluck('version')).to eq(Array.new(150) { |index| "1.0.#{index}" })
    end
  end

  context 'when the repository holds Maven packages' do
    it_behaves_like 'reading the selection a page at a time'
  end

  context 'when the repository holds npm packages' do
    let(:format) { 'npm' }
    let(:repository_name) { 'npm-releases' }
    let(:package_body) { { 'id' => package_id, 'name' => 'payment-core' } }

    it_behaves_like 'reading the selection a page at a time'
  end

  context 'with filters and a sort' do
    let(:selection_arguments) do
      '(sort: VERSION_ASC, createdAfter: "2026-07-01T00:00:00.250Z", ' \
        'createdBefore: "2026-07-31T23:59:59Z", search: "1.0")'
    end

    let(:sort_query) { { 'sort' => 'version', 'order' => 'asc' } }
    let(:filters) do
      { 'created_after' => '2026-07-01T00:00:00.250000Z', 'created_before' => '2026-07-31T23:59:59.000000Z',
        'search' => '1.0' }
    end

    it 'forwards the filters and the sort on every read', :aggregate_failures do
      pages = stub_version_pages(Array.new(120) { |index| version_row(index) }, filters: filters)

      post_query

      expect(graphql_errors).to be_nil
      expect(selection['nodes'].size).to eq(120)
      expect(pages).to all(have_been_requested.once)
    end

    where(:case_name, :row) do
      'published before createdAfter' | { 'created_at' => '2026-06-30T23:59:59Z' }
      'published after createdBefore' | { 'created_at' => '2026-08-01T00:00:00Z' }
      'with no published time'        | { 'created_at' => nil }
      'whose version lacks the term'  | { 'version' => '2.1.3' }
    end

    with_them do
      it 'fails the field rather than select a row outside the filters', :aggregate_failures do
        rows = Array.new(150) { |index| version_row(index) }
        rows[120] = rows[120].merge(row)
        pages = stub_version_pages(rows, filters: filters, per_page: 100)

        post_query

        expect(selection).to be_nil
        expect(graphql_errors).to contain_exactly(
          a_hash_including('message' => 'The Artifact Registry service is unavailable.')
        )
        expect(pages).to all(have_been_requested.once)
      end
    end

    it "keeps rows stamped in each bound's own second, fractional or not", :aggregate_failures do
      rows = [version_row(0, created_at: '2026-07-01T00:00:00Z'), version_row(1, created_at: '2026-07-31T23:59:59Z')]
      stub_version_pages(rows, filters: filters)

      post_query

      expect(graphql_errors).to be_nil
      expect(selection['nodes'].pluck('createdAt')).to eq(%w[2026-07-01T00:00:00+00:00 2026-07-31T23:59:59+00:00])
    end

    context 'with a term in a different case from the version' do
      let(:selection_arguments) { '(search: "RC")' }
      let(:sort_query) { { 'sort' => 'created_at', 'order' => 'desc' } }

      it 'keeps the row, matching ignoring case', :aggregate_failures do
        stub_version_pages([version_row(0, version: 'v1.0-rc')], filters: { 'search' => 'RC' })

        post_query

        expect(graphql_errors).to be_nil
        expect(selection['nodes'].pluck('version')).to eq(['v1.0-rc'])
      end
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
        stub_request(:get, versions_url).with(query: hash_including('limit' => '100'))
          .to_return(status: status, body: error_envelope(code: code), headers: json_headers)

        post_query

        expect(selection).to be_nil
        expect(graphql_errors.nil?).to be(resolves_null)
      end
    end

    it 'fails the whole field when the fourth page fails', :aggregate_failures do
      pages = stub_version_pages(Array.new(500) { |index| version_row(index) })
      pages[3] = stub_request(:get, versions_url)
        .with(query: sort_query.merge('limit' => '100', 'cursor' => 'cursor-3'))
        .to_return(status: 503, body: error_envelope(code: 'unavailable'), headers: json_headers)

      post_query

      expect(selection).to be_nil
      expect(graphql_errors).to contain_exactly(
        a_hash_including('message' => 'The Artifact Registry service is unavailable.')
      )
      expect(pages.first(3)).to all(have_been_requested.once)
      expect(pages[3]).to have_been_requested.once
      expect(pages[4]).not_to have_been_requested
    end

    it 'fails the whole field when a page names a next page it gives no cursor for', :aggregate_failures do
      stub_request(:get, versions_url).with(query: sort_query.merge('limit' => '100'))
        .to_return(status: 200, body: Array.new(100) { |index| version_row(index) }.to_json,
          headers: json_headers.merge('Link' => %(<#{versions_url}?limit=100>; rel="next")))

      post_query

      expect(selection).to be_nil
      expect(graphql_errors).to contain_exactly(
        a_hash_including('message' => 'The Artifact Registry service is unavailable.')
      )
    end

    it 'fails the whole field on a transport failure' do
      stub_request(:get, versions_url).with(query: hash_including('limit' => '100')).to_timeout

      post_query

      expect(graphql_errors).to contain_exactly(
        a_hash_including('message' => 'The Artifact Registry service is unavailable.')
      )
    end
  end

  context 'when the operation selects the field twice' do
    let(:query) do
      <<~QUERY
        query($id: OrganizationsOrganizationID!, $name: String!, $packageId: ID!) {
          organization(id: $id) {
            artifactRegistryRepository(name: $name) {
              package(id: $packageId) {
                ... on ArtifactRegistryMavenPackageDetails {
                  first: versionSelection { hasMore }
                  second: versionSelection(search: "1") { hasMore }
                }
              }
            }
          }
        }
      QUERY
    end

    it 'raises on the second resolution, after one list read', :aggregate_failures do
      list = stub_request(:get, versions_url).with(query: hash_including('limit' => '100'))
        .to_return(status: 200, body: [version_row(1)].to_json, headers: json_headers)

      post_query

      expect(graphql_errors).to include(a_hash_including(
        'message' => 'A version or manifest selection can be requested only once per HTTP request.'
      ))
      expect(list).to have_been_requested.once
    end
  end

  context 'when a multiplexed request runs the selection in two operations' do
    it 'raises in the second operation, after one list read', :aggregate_failures do
      list = stub_request(:get, versions_url).with(query: hash_including('limit' => '100'))
        .to_return(status: 200, body: [version_row(1)].to_json, headers: json_headers)
      variables = { id: organization.to_global_id.to_s, name: repository_name, packageId: package_id }

      post_multiplex(
        [{ query: query, variables: variables }, { query: "#{query}\n", variables: variables }],
        current_user: organization_user
      )

      expect(json_response.second['errors']).to include(a_hash_including(
        'message' => 'A version or manifest selection can be requested only once per HTTP request.'
      ))
      expect(list).to have_been_requested.once
    end
  end

  context 'when the fields under nodes cost past the complexity limit' do
    # Priced as one row, these fields would cost far under the limit; priced per row, they pass it.
    let(:selection_fields) do
      'nodes { id version createdAt sizeBytes distTags commitSha commitPath ' \
        'createdBy { id username name webUrl avatarUrl } project { id name fullPath webUrl description } ' \
        'job { id name status } } hasMore'
    end

    it 'rejects the query before it reads the list', :aggregate_failures do
      post_query

      expect(graphql_errors).to include(a_hash_including(
        'message' => a_string_ending_with("which exceeds max complexity of #{GitlabSchema::AUTHENTICATED_MAX_COMPLEXITY}")
      ))
      expect(a_request(:get, versions_url).with(query: hash_including({}))).not_to have_been_made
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
      expect(a_request(:get, versions_url).with(query: hash_including({}))).not_to have_been_made
    end
  end
end
