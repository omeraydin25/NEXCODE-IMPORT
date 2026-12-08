# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Creating an Artifact Registry RPM signing key', feature_category: :artifact_registry do
  include GraphqlHelpers
  using RSpec::Parameterized::TableSyntax

  include_context 'with an Artifact Registry RPM signing key mutation'

  let(:input) { { 'name' => 'release-2026' } }
  let(:mutation) do
    graphql_mutation(:artifact_registry_rpm_signing_key_create, input,
      'errors signingKey { id name algorithm fingerprint publicKey default }')
  end

  let(:ar_method) { :post }
  let(:ar_url) { keys_url }

  def mutation_response
    graphql_mutation_response(:artifact_registry_rpm_signing_key_create)
  end

  it 'creates the key as the current user and returns it', :aggregate_failures do
    request = stub_request(:post, keys_url)
      .with(body: { name: 'release-2026' }.to_json, headers: { 'Authorization' => "Bearer #{token}" })
      .to_return(status: 201, headers: json_headers, body: key_body.to_json)

    post_graphql_mutation(mutation, current_user: current_user)

    expect(graphql_errors).to be_nil
    expect(request).to have_been_requested.once
    expect(mutation_response['errors']).to eq([])
    expect(mutation_response['signingKey']).to eq(
      'id' => key_id, 'name' => 'release-2026', 'algorithm' => 'RSA3072',
      'fingerprint' => 'A1B2C3D4E5F60718293A4B5C6D7E8F9012345678', 'publicKey' => 'armored', 'default' => true
    )
  end

  context 'with an algorithm' do
    let(:input) { { 'name' => 'release-2026', 'algorithm' => 'RSA4096' } }

    it 'sends it to AR' do
      request = stub_request(:post, keys_url)
        .with(body: { name: 'release-2026', algorithm: 'rsa4096' }.to_json)
        .to_return(status: 201, headers: json_headers, body: key_body.merge('algorithm' => 'rsa4096').to_json)

      post_graphql_mutation(mutation, current_user: current_user)

      expect(request).to have_been_requested
      expect(mutation_response.dig('signingKey', 'algorithm')).to eq('RSA4096')
    end
  end

  context 'with an explicit null algorithm' do
    let(:input) { { 'name' => 'release-2026', 'algorithm' => nil } }

    it 'refuses it rather than dropping it' do
      post_graphql_mutation(mutation, current_user: current_user)

      expect(graphql_errors).to include(a_hash_including('message' => "algorithm can't be null"))
    end
  end

  context 'when AR refuses the key' do
    where(:status, :code, :message) do
      409 | 'name_taken'     | 'another signing key of this format in the namespace has this name'
      422 | 'limit_exceeded' | 'the namespace already holds its maximum number of signing keys of this format'
    end

    with_them do
      it 'returns the AR message in errors and no key', :aggregate_failures do
        stub_request(:post, keys_url).to_return(status: status, headers: json_headers, body: ar_error(code, message))

        post_graphql_mutation(mutation, current_user: current_user)

        expect(graphql_errors).to be_nil
        expect(mutation_response['errors']).to eq([message])
        expect(mutation_response['signingKey']).to be_nil
      end
    end
  end

  it_behaves_like 'an Artifact Registry RPM signing key mutation outage'
  it_behaves_like 'an Artifact Registry RPM signing key mutation gate'
end
