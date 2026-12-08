# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Deleting an Artifact Registry RPM signing key', feature_category: :artifact_registry do
  include GraphqlHelpers
  using RSpec::Parameterized::TableSyntax

  include_context 'with an Artifact Registry RPM signing key mutation'

  let(:mutation) { graphql_mutation(:artifact_registry_rpm_signing_key_delete, { 'id' => key_id }, 'deleted errors') }

  let(:ar_method) { :delete }
  let(:ar_url) { key_url }

  def mutation_response
    graphql_mutation_response(:artifact_registry_rpm_signing_key_delete)
  end

  it 'deletes the key as the current user', :aggregate_failures do
    request = stub_request(:delete, key_url)
      .with(headers: { 'Authorization' => "Bearer #{token}" })
      .to_return(status: 204, body: '')

    post_graphql_mutation(mutation, current_user: current_user)

    expect(graphql_errors).to be_nil
    expect(request).to have_been_requested.once
    expect(mutation_response).to eq('deleted' => true, 'errors' => [])
  end

  it 'succeeds with deleted false when AR answers not_found, so nothing changed' do
    stub_request(:delete, key_url)
      .to_return(status: 404, headers: json_headers, body: ar_error('not_found', 'signing key not found'))

    post_graphql_mutation(mutation, current_user: current_user)

    expect(mutation_response).to eq('deleted' => false, 'errors' => [])
  end

  context 'when AR refuses the delete' do
    where(:code, :message) do
      'signing_key_in_use'  | 'a repository selects this signing key, including a deleted repository not yet purged'
      'signing_key_default' | 'the signing key is the default; set another key as the default first'
    end

    with_them do
      it 'returns the AR message in errors' do
        stub_request(:delete, key_url).to_return(status: 409, headers: json_headers, body: ar_error(code, message))

        post_graphql_mutation(mutation, current_user: current_user)

        expect(mutation_response).to eq('deleted' => nil, 'errors' => [message])
      end
    end
  end

  it_behaves_like 'an Artifact Registry RPM signing key mutation outage'
  it_behaves_like 'an Artifact Registry RPM signing key mutation gate'
end
