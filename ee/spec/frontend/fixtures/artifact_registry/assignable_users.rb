# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Artifact Registry repository assignable users (JavaScript fixtures)',
  feature_category: :artifact_registry do
  include GraphqlHelpers
  include JavaScriptFixturesHelpers

  query_path = 'packages_and_registries/artifact_registry/graphql/queries/get_repository_assignable_users.query.graphql'

  let_it_be(:organization) { create(:organization) }
  let_it_be(:user) { create(:user, :organization_owner, organization: organization) }
  let_it_be(:assigned_user) { create(:user, name: 'Searchable Assigned', organization: organization) }
  let_it_be(:namespace_viewer) do
    create(:user, name: 'Searchable Namespace Viewer', username: 'namespace-viewer', organization: organization)
  end

  let_it_be(:free_user) do
    create(:user, name: 'Searchable Free', username: 'free-user', organization: organization)
  end

  let(:base_url) { 'https://artifact-registry.example.test' }
  let(:slug) { 'resolved-handle' }
  let(:json_headers) { { 'Content-Type' => 'application/json' } }
  let(:repository_name) { 'maven-releases' }
  let(:repository_id) { '01937b2e-0000-7000-8000-000000000501' }
  let(:repository_url) { "#{base_url}/api/v1/#{slug}/repositories/#{repository_name}" }
  let(:repository_body) do
    { 'id' => repository_id, 'name' => repository_name, 'format' => 'maven', 'kind' => 'hosted',
      'visibility' => 'private' }
  end

  let(:graphql_query) { get_graphql_query_as_string(query_path, ee: true) }
  let(:client) { instance_double(Authn::IamService::LookupRelationshipsClient) }

  include_context 'with a resolved Artifact Registry handle'
  include_context 'with Artifact Registry fixture setup'

  def relationship(member, on:, role: nil)
    ::Gitlab::Iam::Relationships::V1::Relationship.new(
      subject: ::Gitlab::Iam::Relationships::V1::Subject.new(
        identity: ::Gitlab::Iam::Relationships::V1::Identity.new(local_id: member.id.to_s)
      ),
      object: ::Gitlab::Iam::Relationships::V1::Object.new(id: on),
      kind: :KIND_ASSIGNMENT,
      role: role && ::Gitlab::Iam::Relationships::V1::Role.new(id: ArtifactRegistry::Roles.uuid_for(role))
    )
  end

  before do
    stub_request(:get, repository_url)
      .to_return(status: 200, headers: json_headers, body: repository_body.to_json)
    stub_request(:post, "#{namespace_url}/repositories/verifications").to_return(status: 204)

    issuer = instance_double(Authn::TokenExchange::TokenIssuer, token: 'ar-token')
    allow(Authn::TokenExchange::TokenIssuer).to receive(:new).and_return(issuer)
    allow(Authn::IamDataAccessService).to receive(:configured?).and_return(true)
    allow(Authn::IamService::LookupRelationshipsClient).to receive(:new).and_return(client)
    allow(client).to receive(:read)
      .and_return(::Gitlab::Iam::Lookup::V1::ReadRelationshipsResponse.new(relationships: []))
    allow(client).to receive(:lookup) do |objects:, subjects:, **|
      relationships =
        if objects.first[:id] == repository_id
          [relationship(assigned_user, on: repository_id)]
        else
          [relationship(namespace_viewer, on: namespace_mapping.ar_namespace_id, role: :artifact_viewer)]
        end

      requested = subjects.map { |subject| subject[:id] }

      ::Gitlab::Iam::Lookup::V1::LookupRelationshipsResponse.new(
        relationships: relationships.select { |r| requested.include?(r.subject.identity.local_id) },
        next_page_token: ''
      )
    end
  end

  describe GraphQL::Query, 'the member picker search of a repository', type: :request do
    it "ee/graphql/#{query_path}.json", :aggregate_failures do
      post_graphql(graphql_query, current_user: user, variables: {
        organizationId: organization.to_global_id.to_s, name: repository_name, search: 'searchable', first: 20
      })

      expect_graphql_errors_to_be_empty
      nodes = graphql_data_at(:organization, :artifact_registry_repository, :assignable_users, :nodes)

      expect(nodes.map { |node| [node.dig('user', 'username'), node['inheritedRole']] })
        .to contain_exactly(%w[namespace-viewer ARTIFACT_VIEWER], ['free-user', nil])
    end
  end
end
