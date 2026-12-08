# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Reading the organization Artifact Registry RPM signing keys', feature_category: :artifact_registry do
  include GraphqlHelpers

  include_context 'with an Artifact Registry RPM signing key query'

  let(:keys_args) { {} }
  let(:field_selection) do
    query_graphql_field(:rpm_signing_keys, keys_args,
      'nodes { id name algorithm fingerprint publicKey default repositoriesCount } pageInfo { hasNextPage endCursor }')
  end

  let(:field_data) { registry_data&.dig('rpmSigningKeys') }

  def stub_signing_key_read(
    status: 200, body: { signing_keys: [key_body] }.to_json, headers: {}, query: hash_including({})
  )
    stub_request(:get, keys_url)
      .with(query: query, headers: { 'Authorization' => "Bearer token-for-#{current_user.id}" })
      .to_return(status: status, headers: json_headers.merge(headers), body: body)
  end

  it 'lists the keys read as the current user', :aggregate_failures do
    read = stub_signing_key_read

    post_graphql(query, current_user: current_user)

    expect(graphql_errors).to be_nil
    expect(read).to have_been_requested.once
    expect(field_data['nodes']).to contain_exactly(
      'id' => key_id, 'name' => 'release-2026', 'algorithm' => 'RSA4096',
      'fingerprint' => 'A1B2C3D4E5F60718293A4B5C6D7E8F9012345678', 'publicKey' => 'armored', 'default' => true,
      'repositoriesCount' => 3
    )
    expect(field_data['pageInfo']).to eq('hasNextPage' => false, 'endCursor' => nil)
  end

  it_behaves_like 'an Artifact Registry RPM signing key query gate'

  context 'with pagination arguments' do
    let(:keys_args) { { first: 5, after: 'abc' } }

    it 'forwards the limit and cursor, and reads the next cursor from the Link header', :aggregate_failures do
      read = stub_signing_key_read(query: { limit: '5', cursor: 'abc' },
        headers: { 'Link' => %(<#{keys_url}?cursor=nxt>; rel="next") })

      post_graphql(query, current_user: current_user)

      expect(read).to have_been_requested
      expect(field_data['pageInfo']).to eq('hasNextPage' => true, 'endCursor' => 'nxt')
    end
  end

  context 'with first above the page cap' do
    let(:keys_args) { { first: 100 } }

    it 'asks AR for at most the cap' do
      read = stub_signing_key_read(query: { limit: ArtifactRegistry::PaginatesLists::MAX_PAGE_SIZE.to_s })

      post_graphql(query, current_user: current_user)

      expect(read).to have_been_requested
    end
  end

  context 'when AR answers 404' do
    it 'resolves the field null with no error, beside the sibling status', :aggregate_failures do
      stub_signing_key_read(status: 404, body: { error: { code: 'not_found', message: 'namespace not found' } }.to_json)

      post_graphql(query, current_user: current_user)

      expect(graphql_errors).to be_nil
      expect(registry_data['status']).to eq('active')
      expect(field_data).to be_nil
    end
  end

  context 'when AR refuses the read' do
    it 'resolves the field null, as for any read the caller may not make' do
      stub_signing_key_read(status: 403, body: { error: { code: 'forbidden', message: 'no' } }.to_json)

      post_graphql(query, current_user: current_user)

      expect(field_data).to be_nil
    end
  end
end
