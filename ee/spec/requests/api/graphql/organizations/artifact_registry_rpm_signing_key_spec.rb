# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Reading one organization Artifact Registry RPM signing key', feature_category: :artifact_registry do
  include GraphqlHelpers

  include_context 'with an Artifact Registry RPM signing key query'

  let(:requested_id) { key_id }
  let(:key_url) { "#{keys_url}/#{key_id}" }
  let(:field_selection) do
    query_graphql_field(:rpm_signing_key, { id: requested_id }, 'id name algorithm fingerprint default')
  end

  let(:field_data) { registry_data&.dig('rpmSigningKey') }

  def stub_signing_key_read(status: 200, body: key_body.to_json, headers: {})
    stub_request(:get, key_url)
      .with(headers: { 'Authorization' => "Bearer token-for-#{current_user.id}" })
      .to_return(status: status, headers: json_headers.merge(headers), body: body)
  end

  it 'returns the key read as the current user', :aggregate_failures do
    read = stub_signing_key_read

    post_graphql(query, current_user: current_user)

    expect(graphql_errors).to be_nil
    expect(read).to have_been_requested.once
    expect(field_data).to eq(
      'id' => key_id, 'name' => 'release-2026', 'algorithm' => 'RSA4096',
      'fingerprint' => 'A1B2C3D4E5F60718293A4B5C6D7E8F9012345678', 'default' => true
    )
  end

  it_behaves_like 'an Artifact Registry RPM signing key query gate'

  context 'when AR answers 404' do
    it 'resolves the field null with no error, beside the sibling status', :aggregate_failures do
      stub_signing_key_read(status: 404,
        body: { error: { code: 'not_found', message: 'signing key not found' } }.to_json)

      post_graphql(query, current_user: current_user)

      expect(graphql_errors).to be_nil
      expect(registry_data['status']).to eq('active')
      expect(field_data).to be_nil
    end
  end

  context 'when the ID is a dot-segment' do
    let(:requested_id) { '..' }

    it 'resolves the field null without a key read or an error', :aggregate_failures do
      read = stub_any_signing_key_read

      post_graphql(query, current_user: current_user)

      expect(graphql_errors).to be_nil
      expect(read).not_to have_been_requested
      expect(field_data).to be_nil
    end
  end

  context 'when AR denies the current user access' do
    it 'resolves the field null with no error, as for any read the caller may not make', :aggregate_failures do
      read = stub_signing_key_read(status: 403, body: { error: { code: 'forbidden', message: 'no' } }.to_json)

      post_graphql(query, current_user: current_user)

      expect(graphql_errors).to be_nil
      expect(read).to have_been_requested.once
      expect(field_data).to be_nil
    end
  end

  context 'when AR refuses the read because of the namespace state' do
    it 'returns the AR error with its code', :aggregate_failures do
      stub_signing_key_read(status: 403,
        body: { error: { code: 'namespace_disabled', message: 'namespace is disabled', request_id: 'req-3' } }.to_json)

      post_graphql(query, current_user: current_user)

      expect(field_data).to be_nil
      expect(graphql_errors).to contain_exactly(a_hash_including(
        'message' => 'namespace is disabled',
        'extensions' => { 'code' => 'namespace_disabled', 'request_id' => 'req-3' }
      ))
    end
  end
end
