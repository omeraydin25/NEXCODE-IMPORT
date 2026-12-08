# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ArtifactRegistry::GrantRoleAssignmentsService, feature_category: :artifact_registry do
  include ExclusiveLeaseHelpers

  let_it_be(:organization) { create(:organization) }
  let_it_be(:namespace_mapping) { create(:artifact_registry_namespace_mapping, organization: organization) }

  let_it_be(:current_user) { create(:user, organization: organization) }
  let_it_be(:assignee_a) { create(:user, organization: organization) }
  let_it_be(:assignee_b) { create(:user, organization: organization) }

  let(:resource_id) { Gitlab::Utils.uuid_v7 }
  let(:token) { 'ar-token' }
  let(:client) { instance_double(Authn::IamService::UpdateRelationshipsClient) }
  let(:ar_client) { instance_double(ArtifactRegistry::Client) }
  # The last-admin guard reads the namespace admins through IAM. By default an
  # unrelated user is an admin, so no change here removes the last one.
  let(:lookup_client) { instance_double(Authn::IamService::LookupRelationshipsClient) }
  let(:assignments) do
    [
      { assignee: assignee_a, resource_id: resource_id, role: :artifact_viewer },
      { assignee: assignee_b, resource_id: resource_id, role: :artifact_admin }
    ]
  end

  subject(:execute) do
    described_class.new(current_user: current_user, organization: organization, assignments: assignments).execute
  end

  def admins_response(user_ids, next_page_token: '')
    ::Gitlab::Iam::Lookup::V1::LookupRelationshipsResponse.new(
      relationships: user_ids.map do |user_id|
        ::Gitlab::Iam::Relationships::V1::Relationship.new(
          subject: ::Gitlab::Iam::Relationships::V1::Subject.new(
            identity: ::Gitlab::Iam::Relationships::V1::Identity.new(local_id: user_id.to_s)
          )
        )
      end,
      next_page_token: next_page_token
    )
  end

  before do
    issuer = instance_double(Authn::TokenExchange::TokenIssuer, token: token)
    allow(Authn::TokenExchange::TokenIssuer).to receive(:new).and_return(issuer)

    allow(Authn::IamService::UpdateRelationshipsClient).to receive(:new).and_return(client)
    allow(client).to receive(:grant_roles).and_return(::Gitlab::Iam::Update::V1::WriteRelationshipsResponse.new)

    allow(ArtifactRegistry::Client).to receive(:new).and_return(ar_client)
    allow(ar_client).to receive(:verify_repositories).and_return([])

    allow(Authn::IamService::LookupRelationshipsClient).to receive(:new).and_return(lookup_client)
    allow(lookup_client).to receive(:lookup).and_return(admins_response([non_existing_record_id]))
  end

  context 'when all assignments are valid' do
    it 'writes every assignment in a single call and returns success', :aggregate_failures do
      expect(client).to receive(:grant_roles) do |inputs, organization_uuid:, token:|
        expect(token).to eq('ar-token')
        expect(organization_uuid).to eq(organization.uuid)
        expect(inputs.map { |i| i[:assignee_id] }).to match_array([assignee_a.id, assignee_b.id])
        expect(inputs.map { |i| i[:role_id] })
          .to match_array([ArtifactRegistry::Roles.uuid_for(:artifact_viewer),
            ArtifactRegistry::Roles.uuid_for(:artifact_admin)])
        expect(inputs).to all(include(resource_id: resource_id))

        ::Gitlab::Iam::Update::V1::WriteRelationshipsResponse.new
      end

      result = execute
      expect(result).to be_success
      expect(result.payload[:granted_role_count]).to eq(2)
    end
  end

  # IAM keeps one assignment per user and resource and upserts on write, so a
  # role change is a single grant with the new role, never a revoke first.
  context 'when changing the role of a user who already holds one on the resource' do
    let(:assignments) { [{ assignee: assignee_a, resource_id: resource_id, role: :artifact_admin }] }

    it 'writes the new role in one call without revoking first', :aggregate_failures do
      expect(client).not_to receive(:revoke_roles)
      expect(client).to receive(:grant_roles).once do |inputs, **_kwargs|
        expect(inputs).to contain_exactly(include(
          assignee_id: assignee_a.id,
          resource_id: resource_id,
          role_id: ArtifactRegistry::Roles.uuid_for(:artifact_admin)
        ))

        ::Gitlab::Iam::Update::V1::WriteRelationshipsResponse.new
      end

      expect(execute).to be_success
    end
  end

  context 'when there is no current user' do
    let(:current_user) { nil }

    it 'returns an error and does not call IAM', :aggregate_failures do
      expect(client).not_to receive(:grant_roles)

      result = execute
      expect(result).to be_error
      expect(result.message).to include('signed in')
    end
  end

  context 'when the organization could not be determined' do
    let(:organization) { nil }

    it 'returns an error and does not call IAM', :aggregate_failures do
      expect(client).not_to receive(:grant_roles)

      result = execute
      expect(result).to be_error
      expect(result.message).to include('Organization')
    end
  end

  describe 'the parent named on each object' do
    it 'names the namespace for a repository, so a namespace admin is accepted' do
      expect(client).to receive(:grant_roles) do |inputs, **|
        expect(inputs).to all(include(parent_id: namespace_mapping.ar_namespace_id))
      end

      expect(execute).to be_success
    end

    context 'when the assignment targets the namespace itself' do
      let(:assignments) do
        [{ assignee: assignee_a, resource_id: namespace_mapping.ar_namespace_id, role: :artifact_viewer }]
      end

      it 'names no parent, since an admin there holds the role on the object' do
        expect(client).to receive(:grant_roles) do |inputs, **|
          expect(inputs.first[:parent_id]).to be_nil
        end

        expect(execute).to be_success
      end
    end

    context 'when the organization has no Artifact Registry namespace' do
      let_it_be(:organization) { create(:organization) }
      let_it_be(:current_user) { create(:user, organization: organization) }
      let_it_be(:assignee_a) { create(:user, organization: organization) }

      let(:assignments) do
        [{ assignee: assignee_a, resource_id: namespace_mapping.ar_namespace_id, role: :artifact_viewer }]
      end

      it 'names no parent rather than raising' do
        expect(client).not_to receive(:grant_roles)

        expect(execute).to be_error
      end
    end
  end

  context 'when the caller is a composite identity' do
    let_it_be(:composite_member) { create(:user, organization: organization) }

    let(:current_user) { User.find(composite_member.id).tap(&:composite_identity_enforced!) }

    it 'returns a composite identity error and does not call IAM', :aggregate_failures do
      expect(client).not_to receive(:grant_roles)

      result = execute
      expect(result).to be_error
      expect(result.message).to eq('Composite identity callers cannot grant roles.')
    end
  end

  context 'when the caller is not a member of the organization' do
    let_it_be(:organization) { create(:organization) }

    it 'returns an error and does not call IAM', :aggregate_failures do
      expect(client).not_to receive(:grant_roles)

      result = execute
      expect(result).to be_error
      expect(result.message).to include('another organization')
    end
  end

  # The case that was broken. Accounts stay owned by the default organization
  # while gaining membership of the organizations their groups move into, so a
  # caller granting in a promoted organization is never owned by it.
  context 'when the caller is a member of the organization but not owned by it' do
    let_it_be(:organization) { create(:organization) }
    let_it_be(:namespace_mapping) { create(:artifact_registry_namespace_mapping, organization: organization) }
    let_it_be(:current_user) { create(:user) }
    let_it_be(:assignee_a) { create(:user) }

    let(:assignments) do
      [{ assignee: assignee_a, resource_id: namespace_mapping.ar_namespace_id, role: :artifact_viewer }]
    end

    before do
      create(:organization_user, organization: organization, user: current_user)
      create(:organization_user, organization: organization, user: assignee_a)
    end

    it 'grants the role', :aggregate_failures do
      expect(current_user.organization_id).not_to eq(organization.id)
      expect(client).to receive(:grant_roles)

      expect(execute).to be_success
    end

    it 'mints the token for that organization, not the caller\'s own' do
      expect(Authn::TokenExchange::TokenIssuer).to receive(:new)
        .with(hash_including(organization: organization))
        .and_return(instance_double(Authn::TokenExchange::TokenIssuer, token: token))

      expect(execute).to be_success
    end

    context 'when the assignee is not a member of that organization' do
      before do
        Organizations::OrganizationUser.find_by(organization: organization, user: assignee_a).destroy!
      end

      it 'returns the generic not-found error and writes nothing', :aggregate_failures do
        expect(client).not_to receive(:grant_roles)

        result = execute
        expect(result).to be_error
        expect(result.message).to include('Assignee could not be found')
      end
    end
  end

  context 'when no assignments are given' do
    let(:assignments) { [] }

    it 'returns an error and does not call IAM', :aggregate_failures do
      expect(client).not_to receive(:grant_roles)

      result = execute
      expect(result).to be_error
      expect(result.message).to include('At least one')
    end
  end

  context 'when one assignee belongs to a different organization' do
    let_it_be(:other_org_user) { create(:user, organization: create(:organization)) }

    let(:assignments) do
      [
        { assignee: assignee_a, resource_id: resource_id, role: :artifact_viewer },
        { assignee: other_org_user, resource_id: resource_id, role: :artifact_viewer }
      ]
    end

    it 'writes nothing and returns the generic not-found error', :aggregate_failures do
      expect(client).not_to receive(:grant_roles)

      result = execute
      expect(result).to be_error
      expect(result.message).to include('could not be found')
    end
  end

  context 'when one assignee is nil (user not found)' do
    let(:assignments) do
      [{ assignee: nil, resource_id: resource_id, role: :artifact_viewer }]
    end

    it 'writes nothing and returns the generic not-found error', :aggregate_failures do
      expect(client).not_to receive(:grant_roles)

      result = execute
      expect(result).to be_error
      expect(result.message).to include('could not be found')
    end
  end

  context 'when a nil assignee is submitted alongside a valid one' do
    let(:assignments) do
      [
        { assignee: nil, resource_id: resource_id, role: :artifact_viewer },
        { assignee: assignee_a, resource_id: resource_id, role: :artifact_viewer }
      ]
    end

    it 'reports only the nil assignee, by position', :aggregate_failures do
      expect(client).not_to receive(:grant_roles)

      result = execute
      expect(result).to be_error
      expect(result.message).to eq("Assignment 1 on resource #{resource_id}: Assignee could not be found.")
    end
  end

  context 'when one resource_id is nil' do
    let(:assignments) { [{ assignee: assignee_a, resource_id: nil, role: :artifact_viewer }] }

    it 'writes nothing and returns the invalid UUID message', :aggregate_failures do
      expect(client).not_to receive(:grant_roles)

      result = execute
      expect(result).to be_error
      expect(result.message).to include('UUIDv7')
    end
  end

  context 'when one resource_id is not a valid UUID' do
    let(:assignments) do
      [{ assignee: assignee_a, resource_id: 'not-a-uuid', role: :artifact_viewer }]
    end

    it 'writes nothing and returns the bare message without a position prefix', :aggregate_failures do
      expect(client).not_to receive(:grant_roles)

      result = execute
      expect(result).to be_error
      expect(result.message).to include('UUIDv7')
      expect(result.message).not_to include('Assignment ')
    end
  end

  # IAM only accepts UUIDv7 ids, so any other version is rejected here with a
  # precise message rather than failing at IAM with a generic invalid-request
  # error.
  context 'when one resource_id is a UUIDv4' do
    let(:assignments) do
      [{ assignee: assignee_a, resource_id: 'c7a3b3f4-9d3a-4e46-9c3e-3a1f0b2d4e5f', role: :artifact_viewer }]
    end

    it 'writes nothing and returns an error', :aggregate_failures do
      expect(client).not_to receive(:grant_roles)

      result = execute
      expect(result).to be_error
      expect(result.message).to include('UUIDv7')
    end
  end

  # A grant replaces the role held on a resource, so a grant on the
  # organization would replace the owner's organization_admin.
  context 'when an assignment targets the organization itself' do
    let(:assignments) do
      [{ assignee: assignee_a, resource_id: organization.uuid, role: :artifact_viewer }]
    end

    it 'writes nothing and returns an error', :aggregate_failures do
      expect(client).not_to receive(:grant_roles)

      result = execute
      expect(result).to be_error
      expect(result.message).to include('Organization roles cannot be changed.')
    end
  end

  # IAM only accepts canonical lowercase ids, so the service normalizes case
  # instead of rejecting an uppercase id.
  context 'when one resource_id is an uppercase UUIDv7' do
    let(:assignments) do
      [{ assignee: assignee_a, resource_id: resource_id.upcase, role: :artifact_viewer }]
    end

    it 'downcases the id before writing it', :aggregate_failures do
      expect(client).to receive(:grant_roles) do |inputs, **_kwargs|
        expect(inputs).to all(include(resource_id: resource_id))

        ::Gitlab::Iam::Update::V1::WriteRelationshipsResponse.new
      end

      expect(execute).to be_success
    end
  end

  context 'when one role is unknown' do
    let(:assignments) do
      [{ assignee: assignee_a, resource_id: resource_id, role: :not_a_role }]
    end

    it 'writes nothing and returns an error', :aggregate_failures do
      expect(client).not_to receive(:grant_roles)

      result = execute
      expect(result).to be_error
      expect(result.message).to include('Unknown Artifact Registry role')
    end
  end

  context 'when several assignments are invalid for different reasons' do
    let(:assignments) do
      [
        { assignee: assignee_a, resource_id: 'not-a-uuid', role: :artifact_viewer },
        { assignee: assignee_b, resource_id: resource_id, role: :not_a_role }
      ]
    end

    it 'reports every validation error, identified by position', :aggregate_failures do
      expect(client).not_to receive(:grant_roles)

      result = execute
      expect(result).to be_error
      expect(result.message).to include('Assignment 1 on resource not-a-uuid', 'UUIDv7')
      expect(result.message).to include("Assignment 2 on resource #{resource_id}", 'Unknown Artifact Registry role')
    end
  end

  context 'when an assignee is listed twice for the same resource' do
    let(:assignments) do
      [
        { assignee: assignee_a, resource_id: resource_id, role: :artifact_viewer },
        { assignee: assignee_a, resource_id: resource_id, role: :artifact_admin }
      ]
    end

    it 'writes nothing and returns an error naming the assignee, resource, and roles', :aggregate_failures do
      expect(client).not_to receive(:grant_roles)

      result = execute
      expect(result).to be_error
      expect(result.message).to include('more than once')
      expect(result.message).to include(assignee_a.to_global_id.to_s)
      expect(result.message).to include(resource_id)
      expect(result.message).to include('ARTIFACT_VIEWER', 'ARTIFACT_ADMIN')
    end
  end

  context 'when several assignees are each duplicated' do
    let(:assignments) do
      [
        { assignee: assignee_a, resource_id: resource_id, role: :artifact_viewer },
        { assignee: assignee_a, resource_id: resource_id, role: :artifact_admin },
        { assignee: assignee_b, resource_id: resource_id, role: :artifact_viewer },
        { assignee: assignee_b, resource_id: resource_id, role: :artifact_contributor }
      ]
    end

    it 'lists every duplicated assignee in the error', :aggregate_failures do
      expect(client).not_to receive(:grant_roles)

      result = execute
      expect(result).to be_error
      expect(result.message).to include(assignee_a.to_global_id.to_s)
      expect(result.message).to include(assignee_b.to_global_id.to_s)
    end
  end

  context 'when an assignee is granted on two different resources' do
    let(:other_resource_id) { Gitlab::Utils.uuid_v7 }
    let(:assignments) do
      [
        { assignee: assignee_a, resource_id: resource_id, role: :artifact_viewer },
        { assignee: assignee_a, resource_id: other_resource_id, role: :artifact_admin }
      ]
    end

    it 'is allowed and writes both' do
      expect(client).to receive(:grant_roles)

      expect(execute).to be_success
    end
  end

  describe 'resource verification' do
    it 'never builds a batch beyond the verification cap' do
      # The GraphQL layer caps a bulk grant at MAX_ARRAY_SIZE assignments, so
      # the distinct repository ids passed to verify_repositories stay within
      # the client's batch bound and its ArgumentError guard is unreachable.
      expect(::Types::BaseArgument::MAX_ARRAY_SIZE)
        .to be <= ::ArtifactRegistry::Guards::MAX_VERIFICATION_BATCH
    end

    context 'when the organization has no AR namespace mapping' do
      let_it_be(:organization) { create(:organization) }
      let_it_be(:current_user) { create(:user, organization: organization) }

      let(:assignments) do
        [{ assignee: current_user, resource_id: resource_id, role: :artifact_viewer }]
      end

      it 'fails closed without calling AR or IAM', :aggregate_failures do
        expect(ar_client).not_to receive(:verify_repositories)
        expect(client).not_to receive(:grant_roles)

        result = execute
        expect(result).to be_error
        expect(result.message).to include('not available for this organization')
      end
    end

    context 'when every assignment targets the mapped namespace' do
      let(:assignments) do
        [{ assignee: assignee_a, resource_id: namespace_mapping.ar_namespace_id, role: :artifact_viewer }]
      end

      it 'verifies locally and never calls AR' do
        expect(ar_client).not_to receive(:verify_repositories)
        expect(client).to receive(:grant_roles)

        expect(execute).to be_success
      end
    end

    context 'when assignments target repositories' do
      let(:other_resource_id) { Gitlab::Utils.uuid_v7 }
      let(:assignments) do
        [
          { assignee: assignee_a, resource_id: resource_id, role: :artifact_viewer },
          { assignee: assignee_b, resource_id: resource_id, role: :artifact_admin },
          { assignee: assignee_a, resource_id: other_resource_id, role: :artifact_viewer },
          { assignee: assignee_b, resource_id: namespace_mapping.ar_namespace_id, role: :artifact_viewer }
        ]
      end

      it 'verifies the deduplicated repository ids, excluding the namespace', :aggregate_failures do
        expect(ar_client).to receive(:verify_repositories).with(
          namespace_id: namespace_mapping.ar_namespace_id,
          repository_ids: match_array([resource_id, other_resource_id])
        ).and_return([])
        expect(client).to receive(:grant_roles)

        expect(execute).to be_success
      end

      it 'reports each assignment on a failing resource by position and writes nothing', :aggregate_failures do
        allow(ar_client).to receive(:verify_repositories).and_return([resource_id])
        expect(client).not_to receive(:grant_roles)

        result = execute
        expect(result).to be_error
        expect(result.message).to include("Assignment 1 on resource #{resource_id}", 'could not be found')
        expect(result.message).to include("Assignment 2 on resource #{resource_id}")
        expect(result.message).not_to include('Assignment 3')
        expect(result.message).not_to include('Assignment 4')
      end

      # Every Client::Error subclass reaches the rescue: verify_repositories
      # re-raises anything but a 422, and these are siblings rather than
      # subclasses of each other. Narrowing it would turn the others into a 500.
      {
        'an outage' => ArtifactRegistry::Client::UnavailableError.new('down', status: 503),
        # ServiceCredential#token is nil until the service token is wired, so
        # this is the path every repository-targeted grant takes today.
        'a missing service credential' => ArtifactRegistry::Client::AuthorizationError.new('no credential'),
        # Drift between the mapping row and the namespace AR holds.
        'an unknown namespace' => ArtifactRegistry::Client::ApiError.new('gone', status: 404)
      }.each do |label, error|
        it "fails closed on #{label}", :aggregate_failures do
          allow(ar_client).to receive(:verify_repositories).and_raise(error)
          expect(Gitlab::ErrorTracking).to receive(:track_exception).with(error)
          expect(client).not_to receive(:grant_roles)

          result = execute
          expect(result).to be_error
          expect(result.message).to include('service is unavailable')
        end
      end

      # The client's input guards raise ArgumentError, which is outside
      # Client::Error. Without the rescue covering it this reaches the caller as
      # a 500 rather than a refusal.
      it 'fails closed when the client rejects its input', :aggregate_failures do
        allow(ar_client).to receive(:verify_repositories)
          .and_raise(ArgumentError, 'namespace_id must be a canonical UUID')
        expect(Gitlab::ErrorTracking).to receive(:track_exception).with(instance_of(ArgumentError))
        expect(client).not_to receive(:grant_roles)

        result = execute
        expect(result).to be_error
        expect(result.message).to include('service is unavailable')
      end
    end

    # The client already drops ids nobody submitted; this guards against a
    # collaborator that stops doing so. Both arities, because single and bulk
    # formatting failed differently (NoMethodError vs a blank message).
    context 'when the verdict names no submitted resource' do
      let(:stray_id) { Gitlab::Utils.uuid_v7 }

      before do
        allow(ar_client).to receive(:verify_repositories).and_return([stray_id])
      end

      context 'with a single assignment' do
        let(:assignments) do
          [{ assignee: assignee_a, resource_id: resource_id, role: :artifact_viewer }]
        end

        it 'fails closed on the unreadable verdict', :aggregate_failures do
          expect(Gitlab::ErrorTracking).to receive(:track_exception)
            .with(an_object_having_attributes(
              class: ArtifactRegistry::Client::UnavailableError,
              message: /named no submitted resource/
            ))
          expect(client).not_to receive(:grant_roles)

          result = execute
          expect(result).to be_error
          expect(result.message).to include('service is unavailable')
        end
      end

      context 'with several assignments' do
        it 'fails closed rather than reporting a blank message', :aggregate_failures do
          expect(Gitlab::ErrorTracking).to receive(:track_exception)
            .with(an_object_having_attributes(
              class: ArtifactRegistry::Client::UnavailableError,
              message: /named no submitted resource/
            ))
          expect(client).not_to receive(:grant_roles)

          result = execute
          expect(result).to be_error
          expect(result.message).to include('service is unavailable')
        end
      end
    end

    # assignment_error runs before verification. That ordering is what keeps the
    # client's UUIDv7 guard on repository_ids unreachable from user input, so a
    # malformed id can never reach it as an ArgumentError.
    context 'when an assignment is invalid' do
      let(:assignments) do
        [
          { assignee: assignee_a, resource_id: resource_id, role: :artifact_viewer },
          { assignee: assignee_b, resource_id: 'not-a-uuid', role: :artifact_viewer }
        ]
      end

      it 'reports the invalid assignment without contacting AR', :aggregate_failures do
        expect(ar_client).not_to receive(:verify_repositories)
        expect(client).not_to receive(:grant_roles)

        result = execute
        expect(result).to be_error
        expect(result.message).to include('must be a valid UUIDv7')
      end
    end
  end

  context 'when IAM returns an error' do
    {
      permission_denied: s_('ArtifactRegistry|You are not authorized to grant this role on this resource.'),
      unauthenticated: s_('ArtifactRegistry|Could not authenticate with the Artifact Registry service.'),
      invalid_request: s_('ArtifactRegistry|The role assignment request was invalid.'),
      unavailable: s_('ArtifactRegistry|The Artifact Registry service is unavailable.'),
      timeout: s_('ArtifactRegistry|The Artifact Registry service did not respond in time.'),
      unknown: s_('ArtifactRegistry|The role assignment could not be completed.')
    }.each do |reason, expected_message|
      context "with the #{reason} reason" do
        before do
          allow(client).to receive(:grant_roles).and_raise(
            Authn::IamService::UpdateRelationshipsClient::RequestError.new('diagnostic', reason: reason)
          )
        end

        it 'returns a service error with the mapped message and reason', :aggregate_failures do
          result = execute

          expect(result).to be_error
          expect(result.message).to eq(expected_message)
          expect(result.reason).to eq(reason)
        end
      end
    end
  end

  describe 'audit events', :request_store do
    def audit_event_count
      AuditEvents::GroupAuditEvent.count + AuditEvents::InstanceAuditEvent.count
    end

    before do
      stub_licensed_features(audit_events: true, admin_audit_log: true, extended_audit_events: true)
    end

    context 'when the organization has one top-level group' do
      let_it_be(:group) { create(:group, organization: organization) }

      it 'writes one event per assignment, scoped to the group', :aggregate_failures do
        expect { execute }.to change { AuditEvents::GroupAuditEvent.count }.by(2)

        events = AuditEvents::GroupAuditEvent.last(2)
        expect(events.map(&:group_id)).to all(eq(group.id))
        expect(events.map(&:author_id)).to all(eq(current_user.id))
        expect(events.map(&:target_id)).to match_array([assignee_a.id, assignee_b.id])

        { assignee_a => 'artifact_viewer', assignee_b => 'artifact_admin' }.each do |assignee, role|
          event = events.find { |e| e.target_id == assignee.id }

          expect(event.details).to include(
            event_name: 'artifact_registry_role_granted',
            custom_message: "Granted Artifact Registry role #{role} on resource #{resource_id}",
            target_details: assignee.username,
            resource_id: resource_id,
            role: role,
            artifact_registry_namespace_id: namespace_mapping.ar_namespace_id
          )
        end
      end

      context 'when a service account acts on behalf of the caller' do
        let_it_be(:service_account) { create(:user, :ai_service_account) }

        before do
          ::Gitlab::Auth::Identity.link_from_scoped_user(service_account, current_user, context: :authentication)
        end

        it 'records the human author on each event', :aggregate_failures do
          expect { execute }.to change { AuditEvents::GroupAuditEvent.count }.by(2)

          events = AuditEvents::GroupAuditEvent.last(2)
          expect(events.map(&:author_id)).to all(eq(service_account.id))
          expect(events.map(&:details)).to all(include(
            event_name: 'artifact_registry_role_granted',
            human_author_id: current_user.id,
            human_author_username: current_user.username
          ))
        end
      end
    end

    context 'when the organization has no top-level group' do
      it 'falls back to the instance scope' do
        expect { execute }.to change { AuditEvents::InstanceAuditEvent.count }.by(2)
      end
    end

    context 'when the organization has several top-level groups' do
      before_all do
        create_list(:group, 2, organization: organization)
      end

      it 'falls back to the instance scope' do
        expect { execute }.to change { AuditEvents::InstanceAuditEvent.count }.by(2)
      end
    end

    context 'when writing the audit events fails' do
      before do
        allow(::Gitlab::Audit::Auditor).to receive(:audit).and_raise(StandardError, 'audit failed')
        allow(::Gitlab::ErrorTracking).to receive(:track_exception)
      end

      it 'still changes the role and reports the failure', :aggregate_failures do
        expect(execute).to be_success
        expect(::Gitlab::ErrorTracking).to have_received(:track_exception)
          .with(an_instance_of(StandardError), hash_including(event_name: 'artifact_registry_role_granted'))
      end
    end

    context 'when IAM rejects the request' do
      before do
        allow(client).to receive(:grant_roles).and_raise(
          Authn::IamService::UpdateRelationshipsClient::RequestError.new('diagnostic', reason: :unavailable)
        )
      end

      it 'writes no audit event' do
        expect { execute }.not_to change { audit_event_count }
      end
    end
  end

  describe 'internal event tracking', :clean_gitlab_redis_shared_state do
    it 'tracks the request as changing other users\' roles' do
      expect { execute }
        .to trigger_internal_events('grant_artifact_registry_role')
        .with(user: current_user, additional_properties: { property: 'other', value: 2 })
        .and increment_usage_metrics(
          'counts.count_total_grant_artifact_registry_role',
          'counts.count_total_grant_artifact_registry_role_weekly',
          'counts.count_total_grant_artifact_registry_role_monthly',
          'counts.count_total_grant_artifact_registry_role_to_others',
          'counts.count_total_grant_artifact_registry_role_to_others_weekly',
          'counts.count_total_grant_artifact_registry_role_to_others_monthly',
          'redis_hll_counters.count_distinct_user_id_from_grant_artifact_registry_role_weekly',
          'redis_hll_counters.count_distinct_user_id_from_grant_artifact_registry_role_monthly'
        )
    end

    context 'when the only assignee is the caller' do
      let(:assignments) { [{ assignee: current_user, resource_id: resource_id, role: :artifact_viewer }] }

      it 'tracks the request as a self change' do
        expect { execute }
          .to trigger_internal_events('grant_artifact_registry_role')
          .with(user: current_user, additional_properties: { property: 'self', value: 1 })
      end

      it 'does not count a grant to others' do
        expect { execute }.not_to increment_usage_metrics('counts.count_total_grant_artifact_registry_role_to_others')
      end
    end

    context 'when the caller is one of several assignees' do
      let(:assignments) do
        [
          { assignee: current_user, resource_id: resource_id, role: :artifact_viewer },
          { assignee: assignee_a, resource_id: resource_id, role: :artifact_viewer },
          { assignee: assignee_b, resource_id: resource_id, role: :artifact_viewer }
        ]
      end

      it 'tracks the request as changing other users\' roles' do
        expect { execute }
          .to trigger_internal_events('grant_artifact_registry_role')
          .with(user: current_user, additional_properties: { property: 'other', value: 3 })
      end
    end

    context 'when IAM rejects the request' do
      before do
        allow(client).to receive(:grant_roles).and_raise(
          Authn::IamService::UpdateRelationshipsClient::RequestError.new('diagnostic', reason: :unavailable)
        )
      end

      it 'does not track an event' do
        expect { execute }.not_to trigger_internal_events('grant_artifact_registry_role')
      end
    end
  end

  describe 'the last Artifact Admin guard' do
    let(:namespace_id) { namespace_mapping.ar_namespace_id }

    before do
      allow(lookup_client).to receive(:lookup).and_return(admins_response([assignee_a.id]))
    end

    context 'when demoting the only Artifact Admin while promoting another user' do
      let(:assignments) do
        [
          { assignee: assignee_a, resource_id: namespace_id, role: :artifact_viewer },
          { assignee: assignee_b, resource_id: namespace_id, role: :artifact_admin }
        ]
      end

      it 'grants both' do
        expect(client).to receive(:grant_roles)

        expect(execute).to be_success
      end
    end

    context 'when demoting the only Artifact Admin' do
      let(:assignments) { [{ assignee: assignee_a, resource_id: namespace_id, role: :artifact_viewer }] }

      it 'refuses without granting anything', :aggregate_failures do
        expect(client).not_to receive(:grant_roles)

        result = execute
        expect(result).to be_error
        expect(result.reason).to eq(:last_admin)
      end

      it 'does not track an event' do
        expect { execute }.not_to trigger_internal_events('grant_artifact_registry_role')
      end

      context 'when the admins span several pages' do
        before do
          allow(lookup_client).to receive(:lookup)
            .and_return(admins_response([assignee_a.id], next_page_token: 'page-2'), admins_response([assignee_b.id]))
        end

        it 'grants, because another Artifact Admin remains' do
          expect(client).to receive(:grant_roles)

          expect(execute).to be_success
        end
      end

      context 'when the only other Artifact Admin left the organization' do
        let_it_be(:former_member) { create(:user) }

        before do
          allow(lookup_client).to receive(:lookup).and_return(admins_response([assignee_a.id, former_member.id]))
        end

        it 'refuses without granting anything', :aggregate_failures do
          expect(client).not_to receive(:grant_roles)

          expect(execute.reason).to eq(:last_admin)
        end
      end

      context 'when the caller cannot read the namespace Artifact Admins' do
        before do
          allow(lookup_client).to receive(:lookup).and_raise(
            Authn::IamService::LookupRelationshipsClient::RequestError.new('denied', reason: :permission_denied)
          )
        end

        it 'grants' do
          expect(client).to receive(:grant_roles)

          expect(execute).to be_success
        end
      end

      context 'when IAM cannot list the Artifact Admins' do
        before do
          allow(lookup_client).to receive(:lookup).and_raise(
            Authn::IamService::LookupRelationshipsClient::RequestError.new('down', reason: :unavailable)
          )
        end

        it 'fails closed without granting anything', :aggregate_failures do
          expect(client).not_to receive(:grant_roles)

          expect(execute.message).to eq('Could not check the Artifact Admins. Try again.')
        end
      end

      context 'when another role change holds the lease' do
        before do
          stub_exclusive_lease_taken("authz:artifact_registry:last_admin:#{namespace_id}")
        end

        it 'asks the caller to try again', :aggregate_failures do
          expect(client).not_to receive(:grant_roles)

          expect(execute.message).to eq('Another role change is in progress. Try again.')
        end
      end
    end

    context 'when demoting one of several Artifact Admins' do
      let(:assignments) { [{ assignee: assignee_a, resource_id: namespace_id, role: :artifact_viewer }] }

      before do
        allow(lookup_client).to receive(:lookup).and_return(admins_response([assignee_a.id, assignee_b.id]))
      end

      it 'grants' do
        expect(client).to receive(:grant_roles)

        expect(execute).to be_success
      end
    end

    context 'when demoting a user who is not an Artifact Admin' do
      let(:assignments) { [{ assignee: assignee_b, resource_id: namespace_id, role: :artifact_viewer }] }

      it 'grants' do
        expect(client).to receive(:grant_roles)

        expect(execute).to be_success
      end
    end

    context 'when granting Artifact Admin to the only Artifact Admin again' do
      let(:assignments) { [{ assignee: assignee_a, resource_id: namespace_id, role: :artifact_admin }] }

      it 'does not read the admins' do
        expect(lookup_client).not_to receive(:lookup)

        expect(execute).to be_success
      end
    end
  end

  describe 'role granted email' do
    let(:repository_id) { resource_id }
    let(:namespace_id) { namespace_mapping.ar_namespace_id }
    let(:assignments) do
      [
        { assignee: assignee_a, resource_id: repository_id, role: :artifact_viewer },
        { assignee: assignee_b, resource_id: namespace_id, role: :artifact_manager }
      ]
    end

    def grant(resource_id, type, role)
      { 'resource_id' => resource_id, 'resource_type' => type, 'role' => role }
    end

    it 'sends one email to each assignee with what they were granted', :aggregate_failures do
      expect { execute }
        .to have_enqueued_mail(Notify, :artifact_registry_roles_granted_email)
          .with(organization.id, assignee_a.id, [grant(repository_id, 'repository', 'artifact_viewer')])
        .and have_enqueued_mail(Notify, :artifact_registry_roles_granted_email)
          .with(organization.id, assignee_b.id, [grant(namespace_id, 'namespace', 'artifact_manager')])
    end

    context 'when one assignee is granted on two resources' do
      let(:other_repository_id) { Gitlab::Utils.uuid_v7 }
      let(:assignments) do
        [
          { assignee: assignee_a, resource_id: repository_id, role: :artifact_viewer },
          { assignee: assignee_a, resource_id: other_repository_id, role: :artifact_manager }
        ]
      end

      it 'sends a single email listing both grants' do
        expect { execute }
          .to have_enqueued_mail(Notify, :artifact_registry_roles_granted_email).once
            .with(organization.id, assignee_a.id, [
              grant(repository_id, 'repository', 'artifact_viewer'),
              grant(other_repository_id, 'repository', 'artifact_manager')
            ])
      end
    end

    context 'when the caller grants a role to themselves' do
      let(:assignments) do
        [
          { assignee: current_user, resource_id: repository_id, role: :artifact_viewer },
          { assignee: assignee_a, resource_id: repository_id, role: :artifact_viewer }
        ]
      end

      it 'emails only the other assignee' do
        expect { execute }
          .to have_enqueued_mail(Notify, :artifact_registry_roles_granted_email).once
          .and have_enqueued_mail(Notify, :artifact_registry_roles_granted_email)
            .with(organization.id, assignee_a.id, anything)
      end
    end

    context 'when the artifact_registry_role_granted_email flag is disabled' do
      before do
        stub_feature_flags(artifact_registry_role_granted_email: false)
      end

      it 'grants without sending an email', :aggregate_failures do
        expect { expect(execute).to be_success }
          .not_to have_enqueued_mail(Notify, :artifact_registry_roles_granted_email)
      end
    end

    context 'when enqueuing the email raises' do
      before do
        allow(Notify).to receive(:artifact_registry_roles_granted_email).and_raise(StandardError, 'boom')
      end

      it 'still returns success and tracks the error', :aggregate_failures do
        expect(Gitlab::ErrorTracking).to receive(:track_exception)
          .with(an_instance_of(StandardError), organization_id: organization.id)

        expect(execute).to be_success
      end
    end

    shared_examples 'sends no role granted email' do
      it 'does not send an email' do
        expect { execute }.not_to have_enqueued_mail(Notify, :artifact_registry_roles_granted_email)
      end
    end

    context 'when an assignment is invalid' do
      let(:assignments) { [{ assignee: assignee_a, resource_id: 'not-a-uuid', role: :artifact_viewer }] }

      it_behaves_like 'sends no role granted email'
    end

    context 'when an assignment is listed twice' do
      let(:assignments) do
        [
          { assignee: assignee_a, resource_id: repository_id, role: :artifact_viewer },
          { assignee: assignee_a, resource_id: repository_id, role: :artifact_manager }
        ]
      end

      it_behaves_like 'sends no role granted email'
    end

    context 'when a repository fails verification' do
      before do
        allow(ar_client).to receive(:verify_repositories).and_return([repository_id])
      end

      it_behaves_like 'sends no role granted email'
    end

    context 'when the grant would remove the last Artifact Admin' do
      let(:assignments) { [{ assignee: assignee_a, resource_id: namespace_id, role: :artifact_viewer }] }

      before do
        allow(lookup_client).to receive(:lookup).and_return(admins_response([assignee_a.id]))
      end

      it_behaves_like 'sends no role granted email'
    end

    context 'when another role change holds the last-admin lease' do
      let(:assignments) { [{ assignee: assignee_a, resource_id: namespace_id, role: :artifact_viewer }] }

      before do
        stub_exclusive_lease_taken("authz:artifact_registry:last_admin:#{namespace_id}")
      end

      it_behaves_like 'sends no role granted email'
    end

    context 'when IAM rejects the write' do
      before do
        allow(client).to receive(:grant_roles).and_raise(
          Authn::IamService::UpdateRelationshipsClient::RequestError.new('diagnostic', reason: :unavailable)
        )
      end

      it_behaves_like 'sends no role granted email'
    end
  end
end
