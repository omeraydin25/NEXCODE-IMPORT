# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ArtifactRegistry::LookupInheritedRolesService, :request_store, feature_category: :artifact_registry do
  using RSpec::Parameterized::TableSyntax

  let_it_be(:organization) { create(:organization) }
  let_it_be(:namespace_mapping) { create(:artifact_registry_namespace_mapping, organization: organization) }
  let_it_be(:owner) { create(:user, :organization_owner, organization: organization) }
  let_it_be(:member) { create(:user, organization: organization) }
  let_it_be(:assignee) { create(:user, organization: organization) }
  let_it_be(:other_assignee) { create(:user, organization: organization) }

  let(:current_user) { owner }
  let(:assignee_ids) { [assignee.id, other_assignee.id] }
  let(:lookup_client) { instance_double(Authn::IamService::LookupRelationshipsClient) }
  let(:own_role) { nil }
  let(:own_role_object_id) { namespace_mapping.ar_namespace_id }
  let(:assignments) { [assignment_for(assignee.id)] }
  let(:next_page_token) { '' }

  subject(:result) do
    described_class.new(current_user: current_user, organization: organization, assignee_ids: assignee_ids).execute
  end

  before do
    allow(Authn::IamDataAccessService).to receive(:configured?).and_return(true)

    issuer = instance_double(Authn::TokenExchange::TokenIssuer, token: 'ar-token')
    allow(Authn::TokenExchange::TokenIssuer).to receive(:new).and_return(issuer)

    allow(Authn::IamService::LookupRelationshipsClient).to receive(:new).and_return(lookup_client)
    allow(lookup_client).to receive(:read) do |objects:, **|
      held = objects.include?(own_role_object_id) ? Array(own_role) : []

      ::Gitlab::Iam::Lookup::V1::ReadRelationshipsResponse.new(
        relationships: held.map { |role| relationship(role_id: ArtifactRegistry::Roles.uuid_for(role)) }
      )
    end
    allow(lookup_client).to receive(:lookup) do
      ::Gitlab::Iam::Lookup::V1::LookupRelationshipsResponse.new(
        relationships: assignments, next_page_token: next_page_token
      )
    end
  end

  def relationship(role_id:, **attributes)
    ::Gitlab::Iam::Relationships::V1::Relationship.new(
      object: ::Gitlab::Iam::Relationships::V1::Object.new(id: namespace_mapping.ar_namespace_id),
      kind: :KIND_ASSIGNMENT,
      role: ::Gitlab::Iam::Relationships::V1::Role.new(id: role_id),
      **attributes
    )
  end

  def assignment_for(user_id, role_id: ArtifactRegistry::Roles.uuid_for(:artifact_viewer))
    relationship(role_id: role_id, subject: ::Gitlab::Iam::Relationships::V1::Subject.new(
      identity: ::Gitlab::Iam::Relationships::V1::Identity.new(local_id: user_id.to_s)
    ))
  end

  shared_examples 'reading the namespace roles of the requested users' do
    it 'maps each user who holds a role to it, from one filtered lookup on the namespace', :aggregate_failures do
      expect(result).to be_success
      expect(result.payload).to eq(inherited_roles: { assignee.id.to_s => :artifact_viewer })
      expect(Authn::IamService::LookupRelationshipsClient).to have_received(:new)
        .with(timeout: described_class::READ_TIMEOUT_SECONDS).at_least(:once)
      expect(lookup_client).to have_received(:lookup).once.with(
        objects: [{ id: namespace_mapping.ar_namespace_id }],
        kinds: [:KIND_ASSIGNMENT],
        role_ids: [],
        page_size: 2,
        page_token: nil,
        token: 'ar-token',
        subjects: [
          { id: assignee.id.to_s, organization_uuid: organization.uuid },
          { id: other_assignee.id.to_s, organization_uuid: organization.uuid }
        ]
      )
    end
  end

  shared_examples 'answering without a lookup' do
    let(:expected_roles) { {} }

    it 'succeeds and does not look up', :aggregate_failures do
      expect(result).to be_success
      expect(result.payload).to eq(inherited_roles: expected_roles)
      expect(lookup_client).not_to have_received(:lookup)
    end
  end

  context 'when the user is an organization owner' do
    it_behaves_like 'reading the namespace roles of the requested users'

    it 'does not read their own namespace role' do
      result

      expect(lookup_client).not_to have_received(:read)
    end

    context 'when an assignment holds no role' do
      let(:assignments) { [assignment_for(assignee.id).tap { |relationship| relationship.role = nil }] }

      it 'maps the user to no role' do
        expect(result.payload).to eq(inherited_roles: { assignee.id.to_s => nil })
      end
    end

    context 'when an assignment holds a role that is not an Artifact Registry role' do
      let(:assignments) { [assignment_for(assignee.id, role_id: Authz::Organizations::Roles.organization_admin_uuid)] }

      it 'maps the user to no role' do
        expect(result.payload).to eq(inherited_roles: { assignee.id.to_s => nil })
      end
    end
  end

  context 'when the user is an Artifact Admin on the namespace' do
    let(:current_user) { member }
    let(:own_role) { :artifact_admin }

    it_behaves_like 'reading the namespace roles of the requested users'
  end

  context 'when the user is neither an owner nor an Artifact Admin on the namespace' do
    let(:current_user) { member }

    context 'when only other users are requested' do
      where(:own_role, :own_role_object_id) do
        nil               | ref(:namespace_id)
        :artifact_manager | ref(:namespace_id)
        :artifact_admin   | ref(:repository_id)
      end

      with_them do
        let(:namespace_id) { namespace_mapping.ar_namespace_id }
        let(:repository_id) { Gitlab::Utils.uuid_v7 }

        it_behaves_like 'answering without a lookup'
      end
    end

    context 'when the user is among the requested users' do
      let(:assignee_ids) { [assignee.id, member.id] }
      let(:own_role) { :artifact_manager }

      it 'answers their own role alone, from the one read the gate made', :aggregate_failures do
        expect(result).to be_success
        expect(result.payload).to eq(inherited_roles: { member.id.to_s => :artifact_manager })
        expect(lookup_client).not_to have_received(:lookup)
        expect(lookup_client).to have_received(:read).once
          .with(hash_including(subject_id: member.id, objects: [namespace_mapping.ar_namespace_id]))
      end

      context 'when they hold no role on the namespace' do
        let(:own_role) { nil }

        it_behaves_like 'answering without a lookup' do
          let(:expected_roles) { { member.id.to_s => nil } }
        end
      end

      context 'when their own role cannot be read' do
        before do
          allow(lookup_client).to receive(:read)
            .and_raise(Authn::IamService::LookupRelationshipsClient::RequestError.new('x', reason: :timeout))
        end

        it 'fails with the reason', :aggregate_failures do
          expect(result).to be_error
          expect(result.reason).to eq(:timeout)
          expect(result.message).to eq('The Artifact Registry service did not respond in time.')
        end
      end
    end
  end

  context 'when IAM data access is not configured' do
    let(:current_user) { member }

    before do
      allow(Authn::IamDataAccessService).to receive(:configured?).and_return(false)
      allow(lookup_client).to receive(:read).and_raise(
        Authn::IamService::LookupRelationshipsClient::RequestError.new('x', reason: :unavailable)
      )
    end

    context 'when the user is among the requested users' do
      let(:assignee_ids) { [assignee.id, member.id] }

      it 'fails as unavailable', :aggregate_failures do
        expect(result).to be_error
        expect(result.reason).to eq(:unavailable)
        expect(result.message).to eq('The Artifact Registry service is unavailable.')
        expect(lookup_client).not_to have_received(:lookup)
      end
    end

    context 'when only other users are requested' do
      it 'answers no roles without a read', :aggregate_failures do
        expect(result).to be_success
        expect(result.payload).to eq(inherited_roles: {})
        expect(lookup_client).not_to have_received(:read)
        expect(lookup_client).not_to have_received(:lookup)
      end
    end
  end

  context 'when the user is not in the organization' do
    let_it_be(:outsider) { create(:user) }

    let(:current_user) { outsider }
    let(:assignee_ids) { [assignee.id, outsider.id] }

    it 'fails as not found without reaching IAM', :aggregate_failures do
      expect(result).to be_error
      expect(result.reason).to eq(:not_found)
      expect(result.message).to eq('The requested resources could not be found.')
      expect(lookup_client).not_to have_received(:read)
      expect(lookup_client).not_to have_received(:lookup)
      expect(Authn::TokenExchange::TokenIssuer).not_to have_received(:new)
    end
  end

  context 'when the own namespace role of the user cannot be read' do
    let(:current_user) { member }

    before do
      allow(lookup_client).to receive(:read)
        .and_raise(Authn::IamService::LookupRelationshipsClient::RequestError.new('x', reason: :timeout))
    end

    it 'fails with the reason, though only other users are requested', :aggregate_failures do
      expect(assignee_ids).not_to include(member.id)
      expect(result).to be_error
      expect(result.reason).to eq(:timeout)
      expect(result.message).to eq('The Artifact Registry service did not respond in time.')
      expect(lookup_client).not_to have_received(:lookup)
    end
  end

  context 'when there is no user' do
    let(:current_user) { nil }

    it 'fails as signed out without reaching IAM', :aggregate_failures do
      expect(result).to be_error
      expect(result.reason).to eq(:signed_out)
      expect(result.message).to eq('You must be signed in to read role assignments.')
      expect(Authn::IamService::LookupRelationshipsClient).not_to have_received(:new)
    end
  end

  context 'when there is no organization' do
    let(:organization) { nil }

    it 'fails without reaching IAM', :aggregate_failures do
      expect(result).to be_error
      expect(result.message).to eq('Organization could not be determined.')
      expect(Authn::IamService::LookupRelationshipsClient).not_to have_received(:new)
    end
  end

  context 'when no users are requested' do
    let(:assignee_ids) { [] }

    it_behaves_like 'answering without a lookup'
  end

  context 'when a user is requested more than once' do
    let(:assignee_ids) { [assignee.id, assignee.id.to_s] }

    it 'asks for them once, on a page of one' do
      result

      expect(lookup_client).to have_received(:lookup).with(hash_including(
        page_size: 1,
        subjects: [{ id: assignee.id.to_s, organization_uuid: organization.uuid }]
      ))
    end
  end

  context 'when more users are requested than one lookup page holds' do
    let(:assignee_ids) { (1..(described_class::MAX_ASSIGNEES + 1)).to_a }

    it 'fails as an invalid request without calling IAM', :aggregate_failures do
      expect(described_class::MAX_ASSIGNEES).to eq(999)
      expect(result).to be_error
      expect(result.reason).to eq(:invalid_request)
      expect(result.message).to eq('The role assignment lookup request was invalid.')
      expect(lookup_client).not_to have_received(:lookup)
      expect(lookup_client).not_to have_received(:read)
    end

    context 'when the user cannot read the roles of others' do
      let(:current_user) { member }
      let(:own_role) { :artifact_viewer }
      let(:assignee_ids) { super() + [member.id] }

      it 'still answers their own role' do
        expect(result.payload).to eq(inherited_roles: { member.id.to_s => :artifact_viewer })
      end
    end
  end

  context 'when the organization has no Artifact Registry namespace' do
    let_it_be(:organization) { create(:organization) }
    let_it_be(:owner) { create(:user, :organization_owner, organization: organization) }

    it_behaves_like 'answering without a lookup'

    context 'when the user is not an organization owner' do
      let_it_be(:member) { create(:user, organization: organization) }

      let(:current_user) { member }

      it_behaves_like 'answering without a lookup'

      it 'does not read their own namespace role' do
        result

        expect(lookup_client).not_to have_received(:read)
      end
    end
  end

  describe 'an answer wider than the requested users' do
    before do
      allow(Gitlab::AppLogger).to receive(:warn)
    end

    shared_examples 'failing closed' do |unrequested_subject:, next_page:|
      it 'fails as unknown and logs that IAM ignored the filter', :aggregate_failures do
        expect(result).to be_error
        expect(result.reason).to eq(:unknown)
        expect(result.message).to eq('The role assignment lookup could not be completed.')
        expect(result.payload).to be_empty
        expect(Gitlab::AppLogger).to have_received(:warn).with(
          message: 'IAM ignored the subjects filter on an Artifact Registry role lookup',
          Labkit::Fields::CLASS_NAME => described_class.name,
          Labkit::Fields::GL_ORGANIZATION_ID => organization.id,
          unrequested_subject: unrequested_subject,
          next_page: next_page
        )
      end
    end

    context 'when a row names a subject that was not requested' do
      let(:assignments) { [assignment_for(assignee.id), assignment_for(member.id)] }

      it_behaves_like 'failing closed', unrequested_subject: true, next_page: false
    end

    context 'when a row has no identity subject' do
      let(:assignments) { [relationship(role_id: ArtifactRegistry::Roles.uuid_for(:artifact_viewer))] }

      it_behaves_like 'failing closed', unrequested_subject: true, next_page: false
    end

    context 'when IAM reports a next page' do
      let(:next_page_token) { 'next' }

      it_behaves_like 'failing closed', unrequested_subject: false, next_page: true
    end
  end

  context 'when the IAM token cannot be minted' do
    let(:token_error) { RuntimeError.new('no signing key') }

    before do
      issuer = instance_double(Authn::TokenExchange::TokenIssuer)
      allow(issuer).to receive(:token).and_raise(token_error)
      allow(Authn::TokenExchange::TokenIssuer).to receive(:new).and_return(issuer)
      allow(Gitlab::ErrorTracking).to receive(:track_exception)
    end

    shared_examples 'failing as unavailable' do
      it 'fails as unavailable and tracks the error', :aggregate_failures do
        expect(result).to be_error
        expect(result.reason).to eq(:unavailable)
        expect(result.message).to eq('The Artifact Registry service is unavailable.')
        expect(Gitlab::ErrorTracking).to have_received(:track_exception).with(token_error).at_least(:once)
      end
    end

    it_behaves_like 'failing as unavailable'

    context 'when the user is not an organization owner' do
      let(:current_user) { member }

      context 'when only they are requested' do
        let(:assignee_ids) { [member.id] }

        it_behaves_like 'failing as unavailable'
      end

      context 'when only other users are requested' do
        it_behaves_like 'failing as unavailable'
      end
    end
  end

  context 'when IAM fails' do
    where(:reason, :message) do
      :permission_denied | 'You are not authorized to read these role assignments.'
      :not_found         | 'The requested resources could not be found.'
      :invalid_request   | 'The role assignment lookup request was invalid.'
      :unauthenticated   | 'Could not authenticate with the Artifact Registry service.'
      :unavailable       | 'The Artifact Registry service is unavailable.'
      :timeout           | 'The Artifact Registry service did not respond in time.'
      :unknown           | 'The role assignment lookup could not be completed.'
    end

    with_them do
      before do
        allow(lookup_client).to receive(:lookup)
          .and_raise(Authn::IamService::LookupRelationshipsClient::RequestError.new('x', reason: reason))
      end

      it 'fails with the reason and no payload', :aggregate_failures do
        expect(result).to be_error
        expect(result.reason).to eq(reason)
        expect(result.message).to eq(message)
        expect(result.payload).to be_empty
      end
    end
  end
end
