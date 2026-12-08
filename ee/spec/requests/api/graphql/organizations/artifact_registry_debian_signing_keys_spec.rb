# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Reading the organization Artifact Registry Debian signing keys', feature_category: :artifact_registry do
  include GraphqlHelpers

  let_it_be(:organization) { create(:organization) }
  let_it_be(:current_user) { create(:organization_user, organization: organization).user }

  let(:base_url) { 'https://artifact-registry.example.test' }
  let(:json_headers) { { 'Content-Type' => 'application/json' } }
  let(:slug) { 'acme' }
  let(:keys_url) { "#{base_url}/api/v1/#{slug}/debian/signing_keys" }
  let(:key_id) { '0190a8a8-0000-7000-8000-000000000001' }
  let(:key_body) do
    {
      'id' => key_id, 'name' => 'release-2026', 'algorithm' => 'rsa4096',
      'fingerprint' => 'A1B2C3D4E5F60718293A4B5C6D7E8F9012345678', 'public_key' => 'armored', 'default' => true,
      'origin' => 'generated', 'repositories_count' => 3, 'created_at' => '2026-11-30T10:00:00Z', 'created_by' => '1'
    }
  end

  let(:key_fields) do
    'nodes { id name algorithm fingerprint default repositoriesCount } pageInfo { hasNextPage endCursor }'
  end

  let(:keys_args) { {} }

  let(:query) do
    graphql_query_for(
      :organization,
      { id: organization.to_global_id.to_s },
      query_graphql_field(:artifact_registry, {},
        "status #{query_graphql_field(:debian_signing_keys, keys_args, key_fields)}")
    )
  end

  let(:registry_data) { graphql_data.dig('organization', 'artifactRegistry') }
  let(:keys_data) { registry_data&.dig('debianSigningKeys') }

  include_context 'with a resolved Artifact Registry handle'

  before do
    stub_config(artifact_registry: { api_url: base_url })
    allow_next_instance_of(ArtifactRegistry::TokenExchange) do |token_exchange|
      allow(token_exchange).to receive(:token_for) { |user, _org| "token-for-#{user.id}" }
    end
  end

  def stub_keys(status: 200, body: { signing_keys: [key_body] }.to_json, headers: {}, query: hash_including({}))
    stub_request(:get, keys_url)
      .with(query: query, headers: { 'Authorization' => "Bearer token-for-#{current_user.id}" })
      .to_return(status: status, headers: json_headers.merge(headers), body: body)
  end

  it 'lists the keys read as the current user', :aggregate_failures do
    read = stub_keys

    post_graphql(query, current_user: current_user)

    expect(graphql_errors).to be_nil
    expect(read).to have_been_requested.once
    expect(keys_data['nodes']).to contain_exactly(
      'id' => key_id, 'name' => 'release-2026', 'algorithm' => 'RSA4096',
      'fingerprint' => 'A1B2C3D4E5F60718293A4B5C6D7E8F9012345678', 'default' => true,
      'repositoriesCount' => 3
    )
    expect(keys_data['pageInfo']).to eq('hasNextPage' => false, 'endCursor' => nil)
  end

  context 'with pagination arguments' do
    let(:keys_args) { { first: 5, after: 'abc' } }

    it 'forwards the limit and cursor, and reads the next cursor from the Link header', :aggregate_failures do
      read = stub_keys(query: { limit: '5', cursor: 'abc' },
        headers: { 'Link' => %(<#{keys_url}?cursor=nxt>; rel="next") })

      post_graphql(query, current_user: current_user)

      expect(read).to have_been_requested
      expect(keys_data['pageInfo']).to eq('hasNextPage' => true, 'endCursor' => 'nxt')
    end
  end

  context 'with first above the page cap' do
    let(:keys_args) { { first: 100 } }

    it 'asks AR for at most the cap' do
      read = stub_keys(query: { limit: ArtifactRegistry::PaginatesLists::MAX_PAGE_SIZE.to_s })

      post_graphql(query, current_user: current_user)

      expect(read).to have_been_requested
    end
  end

  context 'when the query selects the keys twice under aliases' do
    let(:query) do
      graphql_query_for(
        :organization,
        { id: organization.to_global_id.to_s },
        query_graphql_field(:artifact_registry, {},
          "debianSigningKeys { #{key_fields} } second: debianSigningKeys { #{key_fields} }")
      )
    end

    it 'raises the call-count limit rather than issuing a second key read', :aggregate_failures do
      read = stub_keys

      post_graphql(query, current_user: current_user)

      expect_graphql_errors_to_include(/can be requested only for 1/)
      expect(read).to have_been_requested.once
    end
  end

  context 'when AR answers 404' do
    it 'resolves the field null with no error, beside the sibling status', :aggregate_failures do
      stub_keys(status: 404, body: { error: { code: 'not_found', message: 'namespace not found' } }.to_json)

      post_graphql(query, current_user: current_user)

      expect(graphql_errors).to be_nil
      expect(registry_data['status']).to eq('active')
      expect(keys_data).to be_nil
    end
  end

  context 'when AR refuses the read' do
    it 'resolves the field null, as for any read the caller may not make', :aggregate_failures do
      stub_keys(status: 403, body: { error: { code: 'forbidden', message: 'no' } }.to_json)

      post_graphql(query, current_user: current_user)

      expect(graphql_errors).to be_nil
      expect(keys_data).to be_nil
    end
  end

  context 'when AR refuses the read because of the namespace state' do
    it 'returns the AR error with its code', :aggregate_failures do
      stub_keys(status: 403,
        body: { error: { code: 'namespace_disabled', message: 'namespace is disabled', request_id: 'req-3' } }.to_json)

      post_graphql(query, current_user: current_user)

      expect(keys_data).to be_nil
      expect(graphql_errors).to contain_exactly(a_hash_including(
        'message' => 'namespace is disabled',
        'extensions' => { 'code' => 'namespace_disabled', 'request_id' => 'req-3' }
      ))
    end
  end

  context 'when AR answers a client error other than 401, 403, or 404' do
    it 'returns a top-level error carrying the code and request id', :aggregate_failures do
      stub_keys(status: 422,
        body: { error: { code: 'unprocessable', message: 'bad cursor', request_id: 'req-422' } }.to_json)

      post_graphql(query, current_user: current_user)

      expect(keys_data).to be_nil
      expect(graphql_errors).to contain_exactly(a_hash_including(
        'extensions' => a_hash_including('code' => 'unprocessable', 'request_id' => 'req-422')
      ))
    end
  end

  context 'when AR is unavailable' do
    it 'returns the service unavailable error with the request id and the Retry-After hint', :aggregate_failures do
      stub_keys(status: 503, headers: { 'Retry-After' => '7' },
        body: { error: { code: 'service_unavailable', message: 'busy', request_id: 'req-9' } }.to_json)

      post_graphql(query, current_user: current_user)

      expect(keys_data).to be_nil
      expect(graphql_errors).to contain_exactly(a_hash_including(
        'message' => 'The Artifact Registry service is unavailable.',
        'extensions' => { 'request_id' => 'req-9', 'retry_after' => 7 }
      ))
    end
  end

  context 'when AR answers 404 for the namespace read' do
    before do
      stub_request(:get, namespace_url).to_return(status: 404, headers: json_headers, body: {}.to_json)
    end

    it 'resolves the field null without a key read or an error', :aggregate_failures do
      read = stub_keys

      post_graphql(query, current_user: current_user)

      expect(graphql_errors).to be_nil
      expect(read).not_to have_been_requested
      expect(keys_data).to be_nil
    end
  end

  context 'when the artifact_registry_go_debian_rpm flag is off' do
    before do
      stub_feature_flags(artifact_registry_go_debian_rpm: false)
    end

    it 'resolves the field null without a key read, while the registry still renders', :aggregate_failures do
      read = stub_keys

      post_graphql(query, current_user: current_user)

      expect(graphql_errors).to be_nil
      expect(read).not_to have_been_requested
      expect(registry_data['status']).to eq('active')
      expect(keys_data).to be_nil
    end
  end

  context 'when the artifact_registry_go_debian_rpm flag is on for another organization only' do
    before do
      stub_feature_flags(artifact_registry_go_debian_rpm: create(:organization))
    end

    it 'resolves the field null without a key read', :aggregate_failures do
      read = stub_keys

      post_graphql(query, current_user: current_user)

      expect(read).not_to have_been_requested
      expect(keys_data).to be_nil
    end
  end

  context 'when the artifact_registry_go_debian_rpm flag is on for this organization only' do
    before do
      stub_feature_flags(artifact_registry_go_debian_rpm: organization)
    end

    it 'reads the keys' do
      read = stub_keys

      post_graphql(query, current_user: current_user)

      expect(read).to have_been_requested.once
    end
  end

  context 'when the artifact_registry_ui flag is off' do
    before do
      stub_feature_flags(artifact_registry_ui: false)
    end

    it 'resolves the registry null without a key read', :aggregate_failures do
      read = stub_keys

      post_graphql(query, current_user: current_user)

      expect(read).not_to have_been_requested
      expect(registry_data).to be_nil
    end
  end

  context 'when the request is unauthenticated' do
    it 'resolves the registry null without a key read', :aggregate_failures do
      read = stub_request(:get, keys_url).with(query: hash_including({}))

      post_graphql(query, current_user: nil)

      expect(read).not_to have_been_requested
      expect(registry_data).to be_nil
    end
  end

  context 'when the user is not a member of the organization' do
    it 'resolves the registry null without a key read', :aggregate_failures do
      read = stub_request(:get, keys_url).with(query: hash_including({}))

      post_graphql(query, current_user: create(:user))

      expect(read).not_to have_been_requested
      expect(registry_data).to be_nil
    end
  end

  describe 'granular PAT authorization' do
    before do
      stub_keys
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      :read_organization do
      let(:user) { current_user }
      let(:boundary_object) { :instance }
      let(:request) { post_graphql(query, current_user: user, token: { personal_access_token: pat }) }
      let(:skipped_data_path) { %i[organization artifact_registry debian_signing_keys] }
    end
  end
end
