# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Setting the default Artifact Registry RPM signing key', feature_category: :artifact_registry do
  include GraphqlHelpers

  include_context 'with an Artifact Registry RPM signing key mutation'

  let(:mutation) do
    graphql_mutation(:artifact_registry_rpm_signing_key_set_default, { 'id' => key_id },
      'errors signingKey { id default }')
  end

  let(:ar_method) { :patch }
  let(:ar_url) { key_url }

  def mutation_response
    graphql_mutation_response(:artifact_registry_rpm_signing_key_set_default)
  end

  it 'sends default: true for the key and returns it', :aggregate_failures do
    request = stub_request(:patch, key_url)
      .with(body: { default: true }.to_json, headers: { 'Authorization' => "Bearer #{token}" })
      .to_return(status: 200, headers: json_headers, body: key_body.to_json)

    post_graphql_mutation(mutation, current_user: current_user)

    expect(graphql_errors).to be_nil
    expect(request).to have_been_requested.once
    expect(mutation_response['errors']).to eq([])
    expect(mutation_response['signingKey']).to eq('id' => key_id, 'default' => true)
  end

  it 'returns the AR message in errors for a key AR does not have', :aggregate_failures do
    stub_request(:patch, key_url)
      .to_return(status: 404, headers: json_headers, body: ar_error('not_found', 'signing key not found'))

    post_graphql_mutation(mutation, current_user: current_user)

    expect(mutation_response['errors']).to eq(['signing key not found'])
    expect(mutation_response['signingKey']).to be_nil
  end

  it_behaves_like 'an Artifact Registry RPM signing key mutation outage'
  it_behaves_like 'an Artifact Registry RPM signing key mutation gate'
end
