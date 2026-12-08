# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Types::ArtifactRegistry::RoleAssignmentType, feature_category: :artifact_registry do
  include GraphqlHelpers
  using RSpec::Parameterized::TableSyntax

  specify { expect(described_class.graphql_name).to eq('ArtifactRegistryRoleAssignment') }

  it 'exposes the expected fields' do
    expect(described_class).to have_graphql_fields(
      :resource_id, :role, :assigned_role, :assignee, :granted_by, :created_at, :inherited_role, :user_permissions
    )
  end

  it 'declares no token permission on inheritedRole, because a fine-grained token never reaches the type',
    :aggregate_failures do
    field = described_class.fields['inheritedRole']

    expect(field.directives).not_to include(an_instance_of(Directives::Authz::GranularScope))
    expect(field.description).to include('A fine-grained access token cannot read role assignments')
  end

  describe '#created_at' do
    it 'resolves the relationship timestamp as a time' do
      relationship = ::Gitlab::Iam::Relationships::V1::Relationship.new(
        timestamp: ::Google::Protobuf::Timestamp.new(seconds: 1_700_000_000, nanos: 500_000_000)
      )

      expect(resolve_field(:created_at, relationship)).to eq(Time.at(1_700_000_000, 500, :millisecond))
    end

    it 'returns nil when the timestamp is unset' do
      expect(resolve_field(:created_at, ::Gitlab::Iam::Relationships::V1::Relationship.new)).to be_nil
    end
  end

  describe '#role' do
    def relationship_with(role_id)
      ::Gitlab::Iam::Relationships::V1::Relationship.new(
        role: ::Gitlab::Iam::Relationships::V1::Role.new(id: role_id)
      )
    end

    it 'resolves the Artifact Registry role the assignment holds' do
      role_id = ::ArtifactRegistry::Roles.uuid_for(:artifact_manager)

      expect(resolve_field(:role, relationship_with(role_id))).to eq(:artifact_manager)
    end

    it 'returns nil without logging for a role Artifact Registry does not name', :aggregate_failures do
      expect(Gitlab::AppLogger).not_to receive(:warn)

      expect(resolve_field(:role, relationship_with(SecureRandom.uuid))).to be_nil
    end

    it 'returns nil and logs when the role is missing from RoleEnum' do
      stub_const("#{described_class}::GRANTABLE_ROLES", described_class::GRANTABLE_ROLES - [:artifact_manager])
      role_id = ::ArtifactRegistry::Roles.uuid_for(:artifact_manager)

      expect(Gitlab::AppLogger).to receive(:warn)
        .with(a_hash_including(role_key: :artifact_manager))

      expect(resolve_field(:role, relationship_with(role_id))).to be_nil
    end
  end

  describe '#assignee' do
    it 'resolves the user the role is assigned to' do
      user = create(:user)
      relationship = ::Gitlab::Iam::Relationships::V1::Relationship.new(
        subject: ::Gitlab::Iam::Relationships::V1::Subject.new(
          identity: ::Gitlab::Iam::Relationships::V1::Identity.new(local_id: user.id.to_s)
        )
      )

      expect(batch_sync { resolve_field(:assignee, relationship, current_user: user) }).to eq(user)
    end

    it 'returns nil when the subject is a principal' do
      relationship = ::Gitlab::Iam::Relationships::V1::Relationship.new(
        subject: ::Gitlab::Iam::Relationships::V1::Subject.new(
          principal: ::Gitlab::Iam::Relationships::V1::Principal.new
        )
      )

      expect(resolve_field(:assignee, relationship, current_user: create(:user))).to be_nil
    end
  end

  describe '#inherited_role' do
    let_it_be(:organization) { create(:organization) }
    let_it_be(:namespace_mapping) { create(:artifact_registry_namespace_mapping, organization: organization) }
    let_it_be(:current_user) { create(:user, organization: organization) }
    let_it_be(:assignee) { create(:user, organization: organization) }

    let(:repository_id) { Gitlab::Utils.uuid_v7 }
    let(:context_organization) { organization }
    let(:inherited_roles) { { assignee.id.to_s => :artifact_manager, current_user.id.to_s => :artifact_viewer } }
    let(:service_response) { ServiceResponse.success(payload: { inherited_roles: inherited_roles }) }
    let(:service) { instance_double(::ArtifactRegistry::LookupInheritedRolesService, execute: service_response) }

    before do
      allow(::ArtifactRegistry::LookupInheritedRolesService).to receive(:new).and_return(service)
    end

    def assignment(user_id: assignee.id, object_id: repository_id)
      ::Gitlab::Iam::Relationships::V1::Relationship.new(
        subject: ::Gitlab::Iam::Relationships::V1::Subject.new(
          identity: ::Gitlab::Iam::Relationships::V1::Identity.new(local_id: user_id.to_s)
        ),
        object: ::Gitlab::Iam::Relationships::V1::Object.new(id: object_id)
      )
    end

    def resolve_inherited_role(relationship, user: current_user)
      resolve_field(:inherited_role, relationship,
        current_user: user, ctx: { current_organization: context_organization })
    end

    it 'has a nullable Artifact Registry role type, marked experiment, that names its error codes',
      :aggregate_failures do
      field = described_class.fields['inheritedRole']

      expect(field.type).to be_nullable
      expect(field.type.unwrap.graphql_name).to eq('ArtifactRegistryRole')
      expect(field.deprecation_reason).to include('Introduced in GitLab 19.7')
      expect(field.description).to include('`denied`, `unavailable`, `invalid_request`, or `unknown`')
        .and include('more than 999 users')
    end

    it 'resolves the role the service read for the assignee' do
      expect(batch_sync { resolve_inherited_role(assignment) }).to eq(:artifact_manager)
    end

    it 'resolves the role of the current user on their own assignment' do
      expect(batch_sync { resolve_inherited_role(assignment(user_id: current_user.id)) }).to eq(:artifact_viewer)
    end

    it 'returns nil for an assignee the service left out' do
      expect(batch_sync { resolve_inherited_role(assignment(user_id: non_existing_record_id)) }).to be_nil
    end

    it 'reads every assignment in the response through one service call', :aggregate_failures do
      relationships = [assignee.id, current_user.id, non_existing_record_id].map { |id| assignment(user_id: id) }

      roles = batch_sync { relationships.map { |relationship| resolve_inherited_role(relationship) } }

      expect(roles).to eq([:artifact_manager, :artifact_viewer, nil])
      expect(::ArtifactRegistry::LookupInheritedRolesService).to have_received(:new).once.with(
        current_user: current_user,
        organization: organization,
        assignee_ids: [assignee.id, current_user.id, non_existing_record_id].map(&:to_s)
      )
    end

    context 'when the service fails' do
      where(:reason, :code) do
        :permission_denied | 'denied'
        :timeout           | 'unavailable'
        :invalid_request   | 'invalid_request'
        :unknown           | 'unknown'
      end

      with_them do
        let(:service_response) { ServiceResponse.error(message: 'lookup failed', reason: reason) }

        it 'raises a resource-not-available error that carries the code' do
          expect { batch_sync { resolve_inherited_role(assignment) } }
            .to raise_error(::Gitlab::Graphql::Errors::ResourceNotAvailable, 'lookup failed') do |error|
              expect(error.extensions).to eq(code: code)
            end
        end
      end
    end

    context 'when the assignment is not on a repository' do
      where(:resource) { [:namespace, :organization] }

      with_them do
        let(:resource_id) { resource == :namespace ? namespace_mapping.ar_namespace_id : organization.uuid }

        it 'returns nil without calling the service', :aggregate_failures do
          expect(resolve_inherited_role(assignment(object_id: resource_id))).to be_nil
          expect(::ArtifactRegistry::LookupInheritedRolesService).not_to have_received(:new)
        end
      end
    end

    context 'when the answer cannot be read' do
      let(:principal_assignment) do
        ::Gitlab::Iam::Relationships::V1::Relationship.new(
          subject: ::Gitlab::Iam::Relationships::V1::Subject.new(
            principal: ::Gitlab::Iam::Relationships::V1::Principal.new
          ),
          object: ::Gitlab::Iam::Relationships::V1::Object.new(id: repository_id)
        )
      end

      it 'returns nil without calling the service when the subject is a principal', :aggregate_failures do
        expect(resolve_inherited_role(principal_assignment)).to be_nil
        expect(::ArtifactRegistry::LookupInheritedRolesService).not_to have_received(:new)
      end

      it 'returns nil without calling the service when there is no current user', :aggregate_failures do
        expect(resolve_inherited_role(assignment, user: nil)).to be_nil
        expect(::ArtifactRegistry::LookupInheritedRolesService).not_to have_received(:new)
      end

      context 'when there is no current organization' do
        let(:context_organization) { nil }

        it 'returns nil without calling the service', :aggregate_failures do
          expect(resolve_inherited_role(assignment)).to be_nil
          expect(::ArtifactRegistry::LookupInheritedRolesService).not_to have_received(:new)
        end
      end

      context 'when the organization has no Artifact Registry namespace' do
        let(:context_organization) { create(:organization) }

        it 'returns nil without calling the service', :aggregate_failures do
          expect(resolve_inherited_role(assignment)).to be_nil
          expect(::ArtifactRegistry::LookupInheritedRolesService).not_to have_received(:new)
        end
      end
    end
  end

  describe '#granted_by' do
    let_it_be(:granter) { create(:user) }
    let_it_be(:other_granter) { create(:user) }

    def tuple(granted_by: nil)
      ::Gitlab::Iam::Relationships::V1::Relationship.new(granted_by: granted_by)
    end

    def granter_subject(local_id)
      ::Gitlab::Iam::Relationships::V1::Subject.new(
        identity: ::Gitlab::Iam::Relationships::V1::Identity.new(local_id: local_id)
      )
    end

    def resolve_granted_by(relationship)
      resolve_field(:granted_by, relationship, current_user: granter)
    end

    it 'resolves the user who granted the role' do
      expect(batch_sync { resolve_granted_by(tuple(granted_by: granter_subject(granter.id.to_s))) }).to eq(granter)
    end

    it 'returns nil when granted_by is unset' do
      expect(resolve_granted_by(tuple)).to be_nil
    end

    it 'returns nil when granted_by is a principal' do
      principal = ::Gitlab::Iam::Relationships::V1::Subject.new(
        principal: ::Gitlab::Iam::Relationships::V1::Principal.new
      )

      expect(resolve_granted_by(tuple(granted_by: principal))).to be_nil
    end

    it 'returns nil when the local_id matches no user' do
      expect(batch_sync { resolve_granted_by(tuple(granted_by: granter_subject(non_existing_record_id.to_s))) })
        .to be_nil
    end

    it 'batches the user lookups' do
      relationships = [granter, other_granter].map { |user| tuple(granted_by: granter_subject(user.id.to_s)) }

      result = batch_sync(max_queries: 1) { relationships.map { |relationship| resolve_granted_by(relationship) } }

      expect(result).to eq([granter, other_granter])
    end
  end
end
