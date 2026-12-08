# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Artifact Registry role assignment inherited role', feature_category: :artifact_registry do
  include GraphqlHelpers

  let_it_be(:current_organization) { create(:organization) }
  let_it_be(:namespace_mapping) { create(:artifact_registry_namespace_mapping, organization: current_organization) }
  let_it_be(:owner) { create(:user, :organization_owner, organization: current_organization) }
  let_it_be(:member) { create(:user, organization: current_organization) }
  let_it_be(:assignee) { create(:user, organization: current_organization) }
  let_it_be(:other_assignee) { create(:user, organization: current_organization) }

  let(:repository_id) { Gitlab::Utils.uuid_v7 }
  let(:namespace_id) { namespace_mapping.ar_namespace_id }
  let(:resource_id) { repository_id }
  let(:current_user) { owner }
  let(:rows) { [assignee, other_assignee, current_user].map { |user| assignment_for(user, on: resource_id) } }
  let(:iam_client) { instance_double(Authn::IamService::LookupRelationshipsClient) }
  let(:own_role) { nil }
  let(:own_role_object_id) { namespace_id }
  let(:namespace_assignments) { [assignment_for(assignee, on: namespace_id, role: :artifact_manager)] }
  let(:next_page_token) { '' }

  let(:query) do
    graphql_query_for(
      :artifact_registry_role_assignments,
      { resourceIds: [resource_id], first: 10 },
      'nodes { inheritedRole assignee { id } }'
    )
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

  def inherited_roles
    graphql_data_at(:artifact_registry_role_assignments, :nodes).to_h do |node|
      [node.dig('assignee', 'id'), node['inheritedRole']]
    end
  end

  def roles_by_user(roles)
    roles.transform_keys { |user| user.to_global_id.to_s }
  end

  before do
    allow_next_instance_of(::ArtifactRegistry::LookupRoleAssignmentsService) do |service|
      allow(service).to receive(:execute)
        .and_return(ServiceResponse.success(payload: { role_assignments: rows, next_page_token: '' }))
    end

    allow(Authn::IamDataAccessService).to receive(:configured?).and_return(true)
    issuer = instance_double(Authn::TokenExchange::TokenIssuer, token: 'ar-token')
    allow(Authn::TokenExchange::TokenIssuer).to receive(:new).and_return(issuer)
    allow(Authn::IamService::LookupRelationshipsClient).to receive(:new).and_return(iam_client)
    allow(iam_client).to receive(:read) do |objects:, **|
      held = objects.include?(own_role_object_id) ? Array(own_role) : []

      ::Gitlab::Iam::Lookup::V1::ReadRelationshipsResponse.new(
        relationships: held.map { |role| assignment_for(current_user, on: own_role_object_id, role: role) }
      )
    end
    allow(iam_client).to receive(:lookup) do
      ::Gitlab::Iam::Lookup::V1::LookupRelationshipsResponse.new(
        relationships: namespace_assignments, next_page_token: next_page_token
      )
    end
  end

  subject(:post_query) { post_graphql(query, current_user: current_user) }

  shared_examples 'returning the namespace role of every row from one lookup' do
    it 'returns the role of each assignee who holds one, from one filtered lookup', :aggregate_failures do
      post_query

      expect(graphql_errors).to be_nil
      expect(inherited_roles).to eq(roles_by_user(
        assignee => 'ARTIFACT_MANAGER', other_assignee => nil, current_user => nil
      ))
      expect(iam_client).to have_received(:lookup).once.with(
        objects: [{ id: namespace_id }],
        kinds: [:KIND_ASSIGNMENT],
        role_ids: [],
        page_size: 3,
        page_token: nil,
        token: 'ar-token',
        subjects: [assignee, other_assignee, current_user].map do |user|
          { id: user.id.to_s, organization_uuid: current_organization.uuid }
        end
      )
    end
  end

  shared_examples 'raising on every row' do |message:, code:|
    it 'returns null with an error that carries the code on each row', :aggregate_failures do
      post_query

      expect(inherited_roles.values).to all(be_nil)
      expect(graphql_errors.size).to eq(rows.size)
      expect(graphql_errors).to all(include('message' => message, 'extensions' => { 'code' => code }))
      expect(graphql_errors.pluck('path')).to match_array(
        Array.new(rows.size) { |index| ['artifactRegistryRoleAssignments', 'nodes', index, 'inheritedRole'] }
      )
    end
  end

  context 'when the user is an organization owner' do
    it_behaves_like 'returning the namespace role of every row from one lookup'

    context 'when the rows are on the namespace or the organization' do
      where(:resource) { [:namespace, :organization] }

      with_them do
        let(:resource_id) { resource == :namespace ? namespace_id : current_organization.uuid }

        it 'returns null without calling IAM', :aggregate_failures do
          post_query

          expect(graphql_errors).to be_nil
          expect(inherited_roles.values).to all(be_nil)
          expect(iam_client).not_to have_received(:lookup)
          expect(iam_client).not_to have_received(:read)
        end
      end
    end

    context 'when a namespace assignment holds a platform role' do
      let(:namespace_assignments) do
        [assignment_for(assignee, on: namespace_id).tap do |relationship|
          relationship.role.id = Authz::Organizations::Roles.organization_admin_uuid
        end]
      end

      it 'returns null for that row and no error', :aggregate_failures do
        post_query

        expect(graphql_errors).to be_nil
        expect(inherited_roles.values).to all(be_nil)
      end
    end

    context 'when IAM answers with a row for a user who was not requested' do
      let(:namespace_assignments) { [assignment_for(member, on: namespace_id)] }

      it_behaves_like 'raising on every row',
        message: 'The role assignment lookup could not be completed.', code: 'unknown'
    end

    context 'when IAM answers with a next page' do
      let(:next_page_token) { 'next' }

      it_behaves_like 'raising on every row',
        message: 'The role assignment lookup could not be completed.', code: 'unknown'
    end

    context 'when the lookup fails' do
      before do
        allow(iam_client).to receive(:lookup)
          .and_raise(Authn::IamService::LookupRelationshipsClient::RequestError.new('x', reason: :permission_denied))
      end

      it_behaves_like 'raising on every row',
        message: 'You are not authorized to read these role assignments.', code: 'denied'
    end

    context 'when the response holds more users than one lookup page' do
      before do
        stub_const('ArtifactRegistry::LookupInheritedRolesService::MAX_ASSIGNEES', rows.size - 1)
      end

      it_behaves_like 'raising on every row',
        message: 'The role assignment lookup request was invalid.', code: 'invalid_request'

      it 'does not call IAM' do
        post_query

        expect(iam_client).not_to have_received(:lookup)
      end
    end

    context 'when the IAM token cannot be minted' do
      before do
        issuer = instance_double(Authn::TokenExchange::TokenIssuer)
        allow(issuer).to receive(:token).and_raise('no signing key')
        allow(Authn::TokenExchange::TokenIssuer).to receive(:new).and_return(issuer)
      end

      it_behaves_like 'raising on every row',
        message: 'The Artifact Registry service is unavailable.', code: 'unavailable'
    end

    context 'with more rows on the page' do
      let(:rows) { [] }

      before do
        allow(iam_client).to receive(:lookup) do
          namespace_object = ::Gitlab::Iam::Relationships::V1::Object.new(id: namespace_id)

          ::Gitlab::Iam::Lookup::V1::LookupRelationshipsResponse.new(
            relationships: rows.map { |row| row.dup.tap { |copy| copy.object = namespace_object } }
          )
        end
      end

      def show_rows(count)
        users = create_list(:user, count, organization: current_organization)
        rows.replace(users.map { |user| assignment_for(user, on: repository_id) })
        users
      end

      it 'does not add database queries or IAM lookups per row', :aggregate_failures do
        show_rows(2)
        post_graphql(query, current_user: current_user)
        control = ActiveRecord::QueryRecorder.new { post_graphql(query, current_user: current_user) }

        users = show_rows(4)

        expect { post_graphql(query, current_user: current_user) }.not_to exceed_query_limit(control)
        expect(inherited_roles).to eq(roles_by_user(users.index_with { 'ARTIFACT_VIEWER' }))
        expect(iam_client).to have_received(:lookup).exactly(3).times
      end
    end
  end

  context 'when the user is an Artifact Admin on the namespace' do
    let(:current_user) { member }
    let(:own_role) { :artifact_admin }
    let(:namespace_assignments) do
      [assignment_for(assignee, on: namespace_id, role: :artifact_manager),
        assignment_for(member, on: namespace_id, role: :artifact_admin)]
    end

    it 'returns the role of every row from one lookup', :aggregate_failures do
      post_query

      expect(graphql_errors).to be_nil
      expect(inherited_roles).to eq(roles_by_user(
        assignee => 'ARTIFACT_MANAGER', other_assignee => nil, member => 'ARTIFACT_ADMIN'
      ))
      expect(iam_client).to have_received(:lookup).once
    end
  end

  context 'when the user is an Artifact Admin on the repository only' do
    let(:current_user) { member }
    let(:own_role) { :artifact_admin }
    let(:own_role_object_id) { repository_id }

    it 'returns null on every row, reading only their own namespace role', :aggregate_failures do
      post_query

      expect(graphql_errors).to be_nil
      expect(inherited_roles.values).to all(be_nil)
      expect(iam_client).not_to have_received(:lookup)
      expect(iam_client).to have_received(:read).once
        .with(hash_including(subject_id: member.id, objects: [namespace_id]))
    end
  end

  context 'when the user holds a lower role on the namespace' do
    let(:current_user) { member }
    let(:own_role) { :artifact_contributor }

    it 'returns their role on their own row alone, without a lookup', :aggregate_failures do
      post_query

      expect(graphql_errors).to be_nil
      expect(inherited_roles).to eq(roles_by_user(
        assignee => nil, other_assignee => nil, member => 'ARTIFACT_CONTRIBUTOR'
      ))
      expect(iam_client).not_to have_received(:lookup)
      expect(iam_client).to have_received(:read).once
    end
  end

  context 'when the own namespace role of the user cannot be read' do
    let(:current_user) { member }

    before do
      allow(iam_client).to receive(:read)
        .and_raise(Authn::IamService::LookupRelationshipsClient::RequestError.new('x', reason: :unavailable))
    end

    it_behaves_like 'raising on every row',
      message: 'The Artifact Registry service is unavailable.', code: 'unavailable'

    context 'when the response holds no row of the user' do
      let(:rows) { [assignee, other_assignee].map { |user| assignment_for(user, on: resource_id) } }

      it_behaves_like 'raising on every row',
        message: 'The Artifact Registry service is unavailable.', code: 'unavailable'
    end
  end

  context 'with a fine-grained personal access token' do
    let(:query) do
      graphql_query_for(
        :artifact_registry_role_assignments,
        { resourceIds: [resource_id], first: 10 },
        'nodes { inheritedRole }'
      )
    end

    it 'returns every assignment as null and reads no roles, even with the role assignment read permission',
      :aggregate_failures do
      pat = create(:granular_pat,
        user: current_user,
        boundary: ::Authz::Boundary.for(:instance),
        permissions: [:read_organization, :read_artifact_registry_role_assignment])

      post_graphql(query, token: { personal_access_token: pat })

      expect(graphql_errors).to be_nil
      expect(graphql_data_at(:artifact_registry_role_assignments, :nodes)).to eq([nil] * rows.size)
      expect(iam_client).not_to have_received(:lookup)
      expect(iam_client).not_to have_received(:read)
    end
  end
end
