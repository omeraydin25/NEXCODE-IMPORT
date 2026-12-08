# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Artifact Registry repository assignable users', feature_category: :artifact_registry do
  include GraphqlHelpers
  using RSpec::Parameterized::TableSyntax

  let_it_be(:organization) { create(:organization) }
  let_it_be(:current_user) { create(:user, :organization_owner, organization: organization) }
  let_it_be(:assigned_user) { create(:user, name: 'Searchable Assigned', organization: organization) }
  let_it_be(:namespace_admin) { create(:user, name: 'Searchable Namespace Admin', organization: organization) }
  let_it_be(:free_user) { create(:user, name: 'Searchable Free', organization: organization) }
  let_it_be(:unrelated_user) { create(:user, name: 'Somebody Else', organization: organization) }

  let(:base_url) { 'https://artifact-registry.example.test' }
  let(:token) { 'ar-request-spec-credential' }
  let(:slug) { 'resolved-handle' }
  let(:json_headers) { { 'Content-Type' => 'application/json' } }
  let(:repository_name) { 'maven-releases' }
  let(:repository_id) { Gitlab::Utils.uuid_v7 }
  let(:repository_url) { "#{base_url}/api/v1/#{slug}/repositories/#{repository_name}" }
  let(:verifications_url) { "#{namespace_url}/repositories/verifications" }
  let(:repository_body) do
    { 'id' => repository_id, 'name' => repository_name, 'format' => 'maven', 'kind' => 'hosted',
      'visibility' => 'private' }
  end

  let(:iam_client) { instance_double(Authn::IamService::LookupRelationshipsClient) }
  let(:assigned_users) { [assigned_user] }

  let(:search) { 'searchable' }
  let(:first) { 20 }
  let(:after) { nil }

  let(:query) do
    <<~QUERY
      query($id: OrganizationsOrganizationID!, $name: String!, $search: String!, $first: Int, $after: String) {
        organization(id: $id) {
          artifactRegistryRepository(name: $name) {
            assignableUsers(search: $search, first: $first, after: $after) {
              nodes { user { id } }
              pageInfo { hasNextPage hasPreviousPage endCursor }
            }
          }
        }
      }
    QUERY
  end

  let(:variables) do
    { id: organization.to_global_id.to_s, name: repository_name, search: search, first: first, after: after }
  end

  include_context 'with a resolved Artifact Registry handle'

  def iam_page(users, next_page_token: '')
    relationships = users.map do |user|
      ::Gitlab::Iam::Relationships::V1::Relationship.new(
        subject: ::Gitlab::Iam::Relationships::V1::Subject.new(
          identity: ::Gitlab::Iam::Relationships::V1::Identity.new(local_id: user.id.to_s)
        ),
        object: ::Gitlab::Iam::Relationships::V1::Object.new(id: repository_id),
        kind: :KIND_ASSIGNMENT
      )
    end

    ::Gitlab::Iam::Lookup::V1::LookupRelationshipsResponse.new(
      relationships: relationships, next_page_token: next_page_token
    )
  end

  def subjects_of(*users)
    users.map { |user| { id: user.id.to_s, organization_uuid: organization.uuid } }
  end

  def repository_assignments_among(subjects)
    iam_page(assigned_users.select { |user| subjects.pluck(:id).include?(user.id.to_s) })
  end

  def assignable_users
    graphql_data_at(:organization, :artifact_registry_repository, :assignable_users)
  end

  def user_ids
    assignable_users['nodes'].map { |node| node.dig('user', 'id') }
  end

  before do
    stub_config(artifact_registry: { api_url: base_url })

    allow_next_instance_of(ArtifactRegistry::TokenExchange) do |token_exchange|
      allow(token_exchange).to receive(:token_for).and_return(token)
    end

    stub_request(:get, repository_url)
      .to_return(status: 200, headers: json_headers, body: repository_body.to_json)
    stub_request(:post, verifications_url).to_return(status: 204)

    issuer = instance_double(Authn::TokenExchange::TokenIssuer, token: 'ar-token')
    allow(Authn::TokenExchange::TokenIssuer).to receive(:new).and_return(issuer)
    allow(Authn::IamService::LookupRelationshipsClient).to receive(:new).and_return(iam_client)
    allow(iam_client).to receive(:lookup) { |subjects:, **| repository_assignments_among(subjects) }
  end

  subject(:post_query) { post_graphql(query, current_user: current_user, variables: variables) }

  it 'returns the matching organization users who hold no direct role on the repository', :aggregate_failures do
    post_query

    expect(graphql_errors).to be_nil
    expect(user_ids).to match_array([namespace_admin.to_global_id.to_s, free_user.to_global_id.to_s])
    expect(assignable_users['pageInfo']).to eq('hasNextPage' => false, 'hasPreviousPage' => false, 'endCursor' => nil)
  end

  it 'looks up the matches on the repository only, naming the namespace as ancestor' do
    post_query

    expect(iam_client).to have_received(:lookup).once.with(hash_including(
      objects: [{ id: repository_id, ancestor_ids: [namespace_mapping.ar_namespace_id] }],
      role_ids: [],
      page_size: 4,
      page_token: nil,
      subjects: subjects_of(assigned_user, namespace_admin, free_user)
    ))
  end

  context 'when more users match' do
    def run_query
      post_graphql(query, current_user: current_user, variables: variables)
    end

    it 'avoids N+1 queries' do
      run_query
      control = ActiveRecord::QueryRecorder.new { run_query }

      create(:user, name: 'Searchable Developer', organization: organization)
      create(:organization_user, organization: organization, user: create(:admin, name: 'Searchable Admin'))

      expect { run_query }.not_to exceed_query_limit(control)
      expect(graphql_data_at(:organization, :artifact_registry_repository, :assignable_users, :nodes).size).to eq(4)
    end
  end

  describe 'pagination' do
    let(:first) { 1 }

    def page_after(cursor)
      post_graphql(query, current_user: current_user, variables: variables.merge(after: cursor))

      assignable_users
    end

    context 'when the first batch of matches all hold a role' do
      it 'reads the next batch to fill the page', :aggregate_failures do
        post_query

        expect(graphql_errors).to be_nil
        expect(user_ids).to eq([namespace_admin.to_global_id.to_s])
        expect(assignable_users['pageInfo']['hasNextPage']).to be(true)
        [assigned_user, namespace_admin].each do |candidate|
          expect(iam_client).to have_received(:lookup)
            .with(hash_including(subjects: subjects_of(candidate))).ordered
        end
      end

      it 'resumes each page after the last returned row, until no match is left', :aggregate_failures do
        first_page = page_after(nil)
        second_page = page_after(first_page.dig('pageInfo', 'endCursor'))
        last_page = page_after(second_page.dig('pageInfo', 'endCursor'))

        expect(second_page['nodes'].pluck('user')).to eq([{ 'id' => free_user.to_global_id.to_s }])
        expect(second_page['pageInfo']).to include('hasNextPage' => true, 'hasPreviousPage' => false)
        expect(last_page['nodes']).to be_empty
        expect(last_page['pageInfo']).to eq('hasNextPage' => false, 'hasPreviousPage' => false, 'endCursor' => nil)
      end
    end

    context 'when the cursor is malformed' do
      let(:after) { 'not-a-cursor' }

      it 'returns an error and makes no IAM call', :aggregate_failures do
        post_query

        expect_graphql_errors_to_include('Invalid cursor.')
        expect(assignable_users).to be_nil
        expect(iam_client).not_to have_received(:lookup)
      end
    end
  end

  context 'when IAM ignores the subject filter' do
    shared_examples 'failing closed' do
      it 'returns the unknown code and no list', :aggregate_failures do
        post_query

        expect_graphql_errors_to_include('The role assignment lookup could not be completed.')
        expect(graphql_errors.first['extensions']).to eq('code' => 'unknown')
        expect(assignable_users).to be_nil
      end
    end

    context 'when it answers with a user who was not requested' do
      before do
        allow(iam_client).to receive(:lookup).and_return(iam_page([unrelated_user]))
      end

      it_behaves_like 'failing closed'
    end

    context 'when it answers with a next page' do
      before do
        allow(iam_client).to receive(:lookup).and_return(iam_page([assigned_user], next_page_token: 'next'))
      end

      it_behaves_like 'failing closed'
    end
  end

  context 'when no user matches the search' do
    let(:search) { 'nobody-by-this-name' }

    it 'returns an empty list and makes no IAM call', :aggregate_failures do
      post_query

      expect(graphql_errors).to be_nil
      expect(user_ids).to be_empty
      expect(assignable_users['pageInfo']['hasNextPage']).to be(false)
      expect(iam_client).not_to have_received(:lookup)
    end
  end

  context 'when the first batch of the search is cancelled' do
    before do
      allow_next_instance_of(Organizations::OrganizationUsersFinder) do |finder|
        allow(finder).to receive(:execute).and_raise(ActiveRecord::QueryCanceled)
      end
    end

    it 'returns the search_too_broad code and no list', :aggregate_failures do
      post_query

      expect_graphql_errors_to_include('The user search took too long. Try a more specific search term.')
      expect(graphql_errors.first['extensions']).to eq('code' => 'search_too_broad')
      expect(assignable_users).to be_nil
    end
  end

  context 'when IAM fails' do
    where(:reason, :code, :message) do
      :permission_denied | 'denied'      | 'You are not authorized to read these role assignments.'
      :unavailable       | 'unavailable' | 'The Artifact Registry service is unavailable.'
      :timeout           | 'unavailable' | 'The Artifact Registry service did not respond in time.'
    end

    with_them do
      before do
        allow(iam_client).to receive(:lookup)
          .and_raise(Authn::IamService::LookupRelationshipsClient::RequestError.new('x', reason: reason))
      end

      it 'returns the mapped code and no list', :aggregate_failures do
        post_query

        expect_graphql_errors_to_include(message)
        expect(graphql_errors.first['extensions']).to eq('code' => code)
        expect(assignable_users).to be_nil
      end
    end
  end

  context 'when the search is too short for partial matching' do
    let(:search) { 'se' }

    it 'returns no partial matches' do
      post_query

      expect(graphql_errors).to be_nil
      expect(user_ids).to be_empty
    end
  end

  context 'when the search is blank' do
    let(:search) { ' ' }

    it 'returns an error and makes no IAM call', :aggregate_failures do
      post_query

      expect_graphql_errors_to_include('`search` must not be blank.')
      expect(assignable_users).to be_nil
      expect(iam_client).not_to have_received(:lookup)
    end
  end

  context 'when the field is selected more than once' do
    let(:query) do
      <<~QUERY
        query($id: OrganizationsOrganizationID!, $name: String!, $search: String!) {
          organization(id: $id) {
            artifactRegistryRepository(name: $name) {
              first: assignableUsers(search: $search) { nodes { user { id } } }
              second: assignableUsers(search: $search) { nodes { user { id } } }
            }
          }
        }
      QUERY
    end

    it 'returns an error for the second selection', :aggregate_failures do
      post_query

      expect_graphql_errors_to_include(
        '"assignableUsers" field can be requested only for 1 ArtifactRegistryRepositoryDetails(s) at a time.'
      )
      expect(iam_client).to have_received(:lookup).once
    end
  end

  context 'when the user cannot read the organization users' do
    let(:current_user) { free_user }

    before do
      stub_feature_flags(organization_members_read_users: false)
    end

    it 'returns the denied code and makes no IAM call', :aggregate_failures do
      post_query

      expect_graphql_errors_to_include(Gitlab::Graphql::Authorize::AuthorizeResource::RESOURCE_ACCESS_ERROR)
      expect(graphql_errors.first['extensions']).to eq('code' => 'denied')
      expect(assignable_users).to be_nil
      expect(iam_client).not_to have_received(:lookup)
    end
  end

  describe 'inheritedRole' do
    let(:namespace_assignments) { [assignment_for(namespace_admin, on: namespace_id, role: :artifact_admin)] }
    let(:namespace_next_page_token) { '' }

    let(:query) do
      <<~QUERY
        query($id: OrganizationsOrganizationID!, $name: String!, $search: String!) {
          organization(id: $id) {
            artifactRegistryRepository(name: $name) {
              assignableUsers(search: $search) { nodes { inheritedRole user { id } } }
            }
          }
        }
      QUERY
    end

    def assignment_for(user, on:, role: :artifact_viewer)
      ::Gitlab::Iam::Relationships::V1::Relationship.new(
        subject: ::Gitlab::Iam::Relationships::V1::Subject.new(
          identity: ::Gitlab::Iam::Relationships::V1::Identity.new(local_id: user.id.to_s)
        ),
        object: ::Gitlab::Iam::Relationships::V1::Object.new(id: on),
        kind: :KIND_ASSIGNMENT,
        role: ::Gitlab::Iam::Relationships::V1::Role.new(id: ArtifactRegistry::Roles.uuid_for(role))
      )
    end

    def namespace_id
      namespace_mapping.ar_namespace_id
    end

    def inherited_roles
      assignable_users['nodes'].to_h do |node|
        [node.dig('user', 'id'), node['inheritedRole']]
      end
    end

    def have_looked_up_namespace_roles_of(*users)
      have_received(:lookup).with(hash_including(
        objects: [{ id: namespace_id }], page_size: users.size, subjects: match_array(subjects_of(*users))
      ))
    end

    before do
      allow(Authn::IamDataAccessService).to receive(:configured?).and_return(true)
      allow(iam_client).to receive(:read)
        .and_return(::Gitlab::Iam::Lookup::V1::ReadRelationshipsResponse.new(relationships: []))
      allow(iam_client).to receive(:lookup) do |objects:, subjects:, **|
        next repository_assignments_among(subjects) unless objects == [{ id: namespace_id }]

        ::Gitlab::Iam::Lookup::V1::LookupRelationshipsResponse.new(
          relationships: namespace_assignments, next_page_token: namespace_next_page_token
        )
      end
    end

    shared_examples 'raising on every candidate' do |message:, code:|
      it 'returns null with an error that carries the code on each candidate', :aggregate_failures do
        post_query

        expect(inherited_roles.values).to eq([nil, nil])
        expect(graphql_errors).to all(include('message' => message, 'extensions' => { 'code' => code }))
        expect(graphql_errors.pluck('path')).to match_array(Array.new(2) do |index|
          ['organization', 'artifactRegistryRepository', 'assignableUsers', 'nodes', index, 'inheritedRole']
        end)
      end
    end

    it 'returns the namespace role of each candidate from one filtered lookup', :aggregate_failures do
      post_query

      expect(graphql_errors).to be_nil
      expect(inherited_roles).to eq(
        namespace_admin.to_global_id.to_s => 'ARTIFACT_ADMIN', free_user.to_global_id.to_s => nil
      )
      expect(iam_client).to have_looked_up_namespace_roles_of(namespace_admin, free_user).once
      expect(iam_client).not_to have_received(:read)
    end

    context 'when IAM answers with a row for a user who was not requested' do
      let(:namespace_assignments) { [assignment_for(unrelated_user, on: namespace_id)] }

      it_behaves_like 'raising on every candidate',
        message: 'The role assignment lookup could not be completed.', code: 'unknown'
    end

    context 'when IAM answers with a next page' do
      let(:namespace_next_page_token) { 'next' }

      it_behaves_like 'raising on every candidate',
        message: 'The role assignment lookup could not be completed.', code: 'unknown'
    end

    context 'when the namespace lookup fails' do
      before do
        allow(iam_client).to receive(:lookup) do |objects:, subjects:, **|
          next repository_assignments_among(subjects) unless objects == [{ id: namespace_id }]

          raise Authn::IamService::LookupRelationshipsClient::RequestError.new('x', reason: :timeout)
        end
      end

      it_behaves_like 'raising on every candidate',
        message: 'The Artifact Registry service did not respond in time.', code: 'unavailable'
    end

    context 'when the role assignments of the repository are selected in the same operation' do
      let(:query) do
        <<~QUERY
          query($id: OrganizationsOrganizationID!, $name: String!, $search: String!, $resourceIds: [String!]) {
            artifactRegistryRoleAssignments(resourceIds: $resourceIds) { nodes { inheritedRole assignee { id } } }
            organization(id: $id) {
              artifactRegistryRepository(name: $name) {
                assignableUsers(search: $search) { nodes { inheritedRole user { id } } }
              }
            }
          }
        QUERY
      end

      let(:variables) { super().merge(resourceIds: [repository_id]) }
      let(:current_organization) { organization }

      before do
        allow(iam_client).to receive(:lookup) do |objects:, subjects: [], **|
          if subjects.empty?
            next ::Gitlab::Iam::Lookup::V1::LookupRelationshipsResponse.new(
              relationships: [assignment_for(assigned_user, on: repository_id)]
            )
          end

          next repository_assignments_among(subjects) unless objects == [{ id: namespace_id }]

          ::Gitlab::Iam::Lookup::V1::LookupRelationshipsResponse.new(
            relationships: [namespace_admin, assigned_user].map do |user|
              assignment_for(user, on: namespace_id, role: :artifact_admin)
            end
          )
        end
      end

      it 'reads the namespace roles of the rows and the candidates in one lookup', :aggregate_failures do
        post_query

        expect(graphql_errors).to be_nil
        expect(graphql_data_at(:artifact_registry_role_assignments, :nodes)).to eq([
          { 'inheritedRole' => 'ARTIFACT_ADMIN', 'assignee' => { 'id' => assigned_user.to_global_id.to_s } }
        ])
        expect(inherited_roles).to eq(
          namespace_admin.to_global_id.to_s => 'ARTIFACT_ADMIN', free_user.to_global_id.to_s => nil
        )
        expect(iam_client).to have_looked_up_namespace_roles_of(assigned_user, namespace_admin, free_user).once
        expect(iam_client).to have_received(:lookup).with(hash_including(objects: [{ id: namespace_id }])).once
      end
    end

    context 'with a fine-grained personal access token' do
      # `user` is left out: its type needs a permission on the user boundary.
      let(:query) do
        <<~QUERY
          query($id: OrganizationsOrganizationID!, $name: String!, $search: String!) {
            organization(id: $id) {
              artifactRegistryRepository(name: $name) {
                assignableUsers(search: $search) { nodes { inheritedRole } }
              }
            }
          }
        QUERY
      end

      def post_with_token(*permissions)
        pat = create(:granular_pat,
          user: current_user, boundary: ::Authz::Boundary.for(:instance), permissions: permissions)

        post_graphql(query, token: { personal_access_token: pat }, variables: variables)
      end

      def inherited_roles
        assignable_users['nodes'].pluck('inheritedRole')
      end

      it 'returns a null role and reads no roles for a token that can only read the organization',
        :aggregate_failures do
        post_with_token(:read_organization)

        expect(graphql_errors).to be_nil
        expect(inherited_roles).to match_array([nil, nil])
        expect(iam_client).not_to have_received(:lookup).with(hash_including(objects: [{ id: namespace_id }]))
        expect(iam_client).not_to have_received(:read)
      end

      it 'returns the roles for a token that can also read Artifact Registry role assignments',
        :aggregate_failures do
        post_with_token(:read_organization, :read_artifact_registry_role_assignment)

        expect(graphql_errors).to be_nil
        expect(inherited_roles).to contain_exactly('ARTIFACT_ADMIN', nil)
        expect(iam_client).to have_looked_up_namespace_roles_of(namespace_admin, free_user).once
      end
    end

    it 'does not add database queries or IAM lookups per candidate', :aggregate_failures do
      post_graphql(query, current_user: current_user, variables: variables)
      control = ActiveRecord::QueryRecorder.new { post_graphql(query, current_user: current_user, variables: variables) }

      create_list(:user, 2, name: 'Searchable Later', organization: organization)

      expect { post_graphql(query, current_user: current_user, variables: variables) }
        .not_to exceed_query_limit(control)
      expect(inherited_roles.size).to eq(4)
      expect(iam_client).to have_received(:lookup)
        .with(hash_including(objects: [{ id: namespace_id }])).exactly(3).times
    end
  end

  it_behaves_like 'rate limited endpoint', rate_limit_key: :autocomplete_users, graphql: true,
    use_second_scope: false do
    # Not post_query: a memoized subject would send only the first request.
    def request
      post_graphql(query, current_user: current_user, variables: variables)
    end
  end

  it 'checks the rate limit before reading from IAM' do
    allow(Gitlab::ApplicationRateLimiter).to receive(:throttled_request?).and_call_original
    allow(Gitlab::ApplicationRateLimiter).to receive(:throttled_request?)
      .with(anything, current_user, :autocomplete_users, scope: { user: current_user }).and_return(true)

    post_query

    expect(graphql_errors).to be_present
    expect(iam_client).not_to have_received(:lookup)
  end
end
