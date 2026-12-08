# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Artifact Registry repository current user access', feature_category: :artifact_registry do
  include GraphqlHelpers

  let_it_be(:organization) { create(:organization) }
  let_it_be(:member) { create(:user, organization: organization) }

  let(:base_url) { 'https://artifact-registry.example.test' }
  let(:slug) { 'resolved-handle' }
  let(:json_headers) { { 'Content-Type' => 'application/json' } }
  let(:repository_name) { 'maven-releases' }
  let(:repository_url) { "#{base_url}/api/v1/#{slug}/repositories/#{repository_name}" }
  let(:repository_body) do
    { 'id' => Gitlab::Utils.uuid_v7, 'name' => repository_name, 'format' => 'maven', 'kind' => 'hosted',
      'visibility' => 'private' }
  end

  let(:iam_client) { instance_double(Authn::IamService::LookupRelationshipsClient) }

  let(:query) do
    <<~QUERY
      query($id: OrganizationsOrganizationID!, $name: String!) {
        organization(id: $id) {
          artifactRegistryRepository(name: $name) {
            currentUserAccess { retainsAccess remainsAdmin canReadInheritedRoles }
          }
        }
      }
    QUERY
  end

  let(:variables) { { id: organization.to_global_id.to_s, name: repository_name } }

  include_context 'with a resolved Artifact Registry handle'

  def read_response
    relationship = ::Gitlab::Iam::Relationships::V1::Relationship.new(
      object: ::Gitlab::Iam::Relationships::V1::Object.new(id: namespace_mapping.ar_namespace_id),
      kind: :KIND_ASSIGNMENT,
      role: ::Gitlab::Iam::Relationships::V1::Role.new(id: ArtifactRegistry::Roles.uuid_for(:artifact_admin))
    )

    ::Gitlab::Iam::Lookup::V1::ReadRelationshipsResponse.new(relationships: [relationship])
  end

  def current_user_access
    graphql_data_at(:organization, :artifact_registry_repository, :current_user_access)
  end

  before do
    stub_config(artifact_registry: { api_url: base_url })

    allow_next_instance_of(ArtifactRegistry::TokenExchange) do |token_exchange|
      allow(token_exchange).to receive(:token_for).and_return('ar-request-spec-credential')
    end

    stub_request(:get, repository_url)
      .to_return(status: 200, headers: json_headers, body: repository_body.to_json)

    issuer = instance_double(Authn::TokenExchange::TokenIssuer, token: 'ar-token')
    allow(Authn::TokenExchange::TokenIssuer).to receive(:new).and_return(issuer)
    allow(Authn::IamService::LookupRelationshipsClient).to receive(:new).and_return(iam_client)
    allow(iam_client).to receive(:read) { read_response }
  end

  subject(:post_query) { post_graphql(query, current_user: member, variables: variables) }

  it 'returns the verdicts from one IAM read', :aggregate_failures do
    post_query

    expect(graphql_errors).to be_nil
    expect(current_user_access).to eq(
      'retainsAccess' => true,
      'remainsAdmin' => true,
      'canReadInheritedRoles' => true
    )
    expect(iam_client).to have_received(:read).once.with(hash_including(
      subject_id: member.id,
      objects: [namespace_mapping.ar_namespace_id]
    ))
  end

  context 'when IAM fails' do
    before do
      allow(iam_client).to receive(:read)
        .and_raise(Authn::IamService::LookupRelationshipsClient::RequestError.new('x', reason: :unavailable))
    end

    it 'returns the mapped code and no value', :aggregate_failures do
      post_query

      expect_graphql_errors_to_include('The Artifact Registry service is unavailable.')
      expect(graphql_errors.first['extensions']).to eq('code' => 'unavailable')
      expect(current_user_access).to be_nil
    end
  end

  context 'when the field is selected more than once' do
    let(:query) do
      <<~QUERY
        query($id: OrganizationsOrganizationID!, $name: String!) {
          organization(id: $id) {
            artifactRegistryRepository(name: $name) {
              first: currentUserAccess { retainsAccess }
              second: currentUserAccess { retainsAccess }
            }
          }
        }
      QUERY
    end

    it 'returns an error for the second selection and reads from IAM once', :aggregate_failures do
      post_query

      expect_graphql_errors_to_include(
        '"currentUserAccess" field can be requested only for 1 ArtifactRegistryRepositoryDetails(s) at a time.'
      )
      expect(iam_client).to have_received(:read).once
    end
  end
end
