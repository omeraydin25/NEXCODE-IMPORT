# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Types::ArtifactRegistry::AssignableUserType, feature_category: :artifact_registry do
  include GraphqlHelpers
  using RSpec::Parameterized::TableSyntax

  let_it_be(:organization) { create(:organization) }
  let_it_be(:current_user) { create(:user, :organization_owner, organization: organization) }
  let_it_be(:candidate) { create(:user, organization: organization) }

  let(:own_organization_user) { organization.organization_users.find_by_user_id(current_user.id) }
  let(:candidate_organization_user) { organization.organization_users.find_by_user_id(candidate.id) }

  specify { expect(described_class.graphql_name).to eq('ArtifactRegistryAssignableUser') }

  it 'exposes the expected fields' do
    expect(described_class).to have_graphql_fields(:user, :inherited_role)
  end

  it 'requires a fine-grained token to hold the role assignment read permission for inheritedRole',
    :aggregate_failures do
    field = described_class.fields['inheritedRole']
    directive = field.directives.find { |d| d.is_a?(Directives::Authz::GranularScope) }

    expect(directive.arguments.keyword_arguments).to include(
      permissions: ['read_artifact_registry_role_assignment'], boundary: 'instance', boundary_type: 'instance'
    )
    expect(field.description).to include('fine-grained access token')
  end

  it 'requires the ability the organization user type requires' do
    expect([described_class, Types::Organizations::OrganizationUserType])
      .to all(require_graphql_authorizations(:read_organization_user))
  end

  it 'has experiment fields of the user and Artifact Registry role types', :aggregate_failures do
    user = described_class.fields['user']
    inherited_role = described_class.fields['inheritedRole']

    expect(user.type.to_type_signature).to eq(Types::Organizations::OrganizationUserType.fields['user'].type.to_type_signature)
    expect(inherited_role.type.to_type_signature).to eq('ArtifactRegistryRole')
    expect([user, inherited_role])
      .to all(have_attributes(deprecation_reason: a_string_including('Introduced in GitLab 19.7')))
    expect(inherited_role.description).to include('`denied`, `unavailable`, `invalid_request`, or `unknown`')
      .and include('more than 999 users')
  end

  describe '#user' do
    it 'resolves the user of the organization user' do
      expect(resolve_field(:user, candidate_organization_user, current_user: current_user)).to eq(candidate)
    end
  end

  describe '#inherited_role' do
    let(:inherited_roles) { { candidate.id.to_s => :artifact_manager } }
    let(:service_response) { ServiceResponse.success(payload: { inherited_roles: inherited_roles }) }
    let(:service) { instance_double(::ArtifactRegistry::LookupInheritedRolesService, execute: service_response) }

    before do
      allow(::ArtifactRegistry::LookupInheritedRolesService).to receive(:new).and_return(service)
    end

    def resolve_inherited_role(organization_user)
      resolve_field(:inherited_role, organization_user, current_user: current_user)
    end

    it 'resolves the role the service read for the user' do
      expect(batch_sync { resolve_inherited_role(candidate_organization_user) }).to eq(:artifact_manager)
    end

    it 'returns nil for a user the service left out' do
      expect(batch_sync { resolve_inherited_role(own_organization_user) }).to be_nil
    end

    it 'reads every candidate through one service call, in the organization of the candidates',
      :aggregate_failures do
      roles = batch_sync do
        [candidate_organization_user, own_organization_user].map { |row| resolve_inherited_role(row) }
      end

      expect(roles).to eq([:artifact_manager, nil])
      expect(::ArtifactRegistry::LookupInheritedRolesService).to have_received(:new).once.with(
        current_user: current_user,
        organization: organization,
        assignee_ids: [candidate.id.to_s, current_user.id.to_s]
      )
    end

    it 'shares the service call with the role assignment rows of the same organization', :aggregate_failures do
      assignment = ::Gitlab::Iam::Relationships::V1::Relationship.new(
        subject: ::Gitlab::Iam::Relationships::V1::Subject.new(
          identity: ::Gitlab::Iam::Relationships::V1::Identity.new(local_id: candidate.id.to_s)
        ),
        object: ::Gitlab::Iam::Relationships::V1::Object.new(id: Gitlab::Utils.uuid_v7)
      )
      create(:artifact_registry_namespace_mapping, organization: organization)

      roles = batch_sync do
        [
          resolve_field(:inherited_role, assignment, object_type: Types::ArtifactRegistry::RoleAssignmentType,
            current_user: current_user, ctx: { current_organization: organization }),
          resolve_inherited_role(own_organization_user)
        ]
      end

      expect(roles).to eq([:artifact_manager, nil])
      expect(::ArtifactRegistry::LookupInheritedRolesService).to have_received(:new).once
        .with(hash_including(assignee_ids: [candidate.id.to_s, current_user.id.to_s]))
    end

    context 'when the service fails' do
      where(:reason, :code) do
        :permission_denied | 'denied'
        :unavailable       | 'unavailable'
        :invalid_request   | 'invalid_request'
        :unknown           | 'unknown'
      end

      with_them do
        let(:service_response) { ServiceResponse.error(message: 'lookup failed', reason: reason) }

        it 'raises a resource-not-available error that carries the code' do
          expect { batch_sync { resolve_inherited_role(candidate_organization_user) } }
            .to raise_error(::Gitlab::Graphql::Errors::ResourceNotAvailable, 'lookup failed') do |error|
              expect(error.extensions).to eq(code: code)
            end
        end
      end
    end
  end
end
