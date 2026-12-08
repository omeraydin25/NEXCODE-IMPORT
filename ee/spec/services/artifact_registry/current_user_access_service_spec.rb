# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ArtifactRegistry::CurrentUserAccessService, feature_category: :artifact_registry do
  using RSpec::Parameterized::TableSyntax

  let_it_be(:organization) { create(:organization) }
  let_it_be(:namespace_mapping) { create(:artifact_registry_namespace_mapping, organization: organization) }
  let_it_be(:member) { create(:user, organization: organization) }
  let_it_be(:owner) { create(:user, :organization_owner, organization: organization) }
  let_it_be(:non_member) { create(:user) }

  let(:current_user) { member }
  let(:lookup_client) { instance_double(Authn::IamService::LookupRelationshipsClient) }
  let(:namespace_roles) { [] }

  subject(:result) { described_class.new(current_user: current_user, organization: organization).execute }

  before do
    issuer = instance_double(Authn::TokenExchange::TokenIssuer, token: 'ar-token')
    allow(Authn::TokenExchange::TokenIssuer).to receive(:new).and_return(issuer)

    allow(Authn::IamService::LookupRelationshipsClient).to receive(:new).and_return(lookup_client)
    allow(lookup_client).to receive(:read) { read_response(namespace_roles) }
  end

  def read_response(role_ids)
    relationships = role_ids.map do |role_id|
      ::Gitlab::Iam::Relationships::V1::Relationship.new(
        object: ::Gitlab::Iam::Relationships::V1::Object.new(id: namespace_mapping.ar_namespace_id),
        role: ::Gitlab::Iam::Relationships::V1::Role.new(id: role_id)
      )
    end

    ::Gitlab::Iam::Lookup::V1::ReadRelationshipsResponse.new(relationships: relationships)
  end

  it "reads the user's own assignment on the namespace, with the short read deadline", :aggregate_failures do
    expect(result).to be_success
    expect(Authn::IamService::LookupRelationshipsClient).to have_received(:new)
      .with(timeout: described_class::READ_TIMEOUT_SECONDS)
    expect(lookup_client).to have_received(:read).once.with(
      subject_id: member.id,
      organization_uuid: organization.uuid,
      objects: [namespace_mapping.ar_namespace_id],
      kinds: [:KIND_ASSIGNMENT],
      token: 'ar-token'
    )
  end

  describe 'the access the user keeps' do
    where(:user, :namespace_role, :retains_access, :remains_admin, :can_read_inherited_roles) do
      ref(:member) | nil                   | false | false | false
      ref(:member) | :artifact_viewer      | true  | false | false
      ref(:member) | :artifact_contributor | true  | false | false
      ref(:member) | :artifact_manager     | true  | false | false
      ref(:member) | :artifact_admin       | true  | true  | true
      ref(:owner)  | nil                   | true  | true  | true
      ref(:owner)  | :artifact_viewer      | true  | true  | true
    end

    with_them do
      let(:current_user) { user }
      let(:namespace_roles) { [ArtifactRegistry::Roles.uuid_for(namespace_role)].compact }

      it 'reports what the namespace role leaves the user with' do
        expect(result.payload).to eq(
          retains_access: retains_access,
          remains_admin: remains_admin,
          can_read_inherited_roles: can_read_inherited_roles
        )
      end
    end
  end

  context 'when the user holds several roles on the namespace' do
    let(:namespace_roles) { [:artifact_admin, :artifact_viewer].map { |role| ArtifactRegistry::Roles.uuid_for(role) } }

    it 'answers from the highest one' do
      expect(result.payload).to include(remains_admin: true, can_read_inherited_roles: true)
    end
  end

  context 'when the access manager check runs in the same request', :request_store do
    before do
      allow(Authn::IamDataAccessService).to receive(:configured?).and_return(true)
    end

    it 'shares one IAM read with it', :aggregate_failures do
      can_grant = ArtifactRegistry::AccessManagerCheckService
        .new(current_user: current_user, organization: organization).execute

      expect(can_grant).to be(false)
      expect(result).to be_success
      expect(lookup_client).to have_received(:read).once
    end
  end

  context 'when the namespace assignment carries a role that is not an Artifact Registry role' do
    let(:namespace_roles) { [SecureRandom.uuid] }

    it 'reports no access kept' do
      expect(result.payload).to include(retains_access: false, remains_admin: false)
    end
  end

  context 'when the namespace assignment carries no role' do
    before do
      relationship = ::Gitlab::Iam::Relationships::V1::Relationship.new(
        object: ::Gitlab::Iam::Relationships::V1::Object.new(id: namespace_mapping.ar_namespace_id)
      )

      allow(lookup_client).to receive(:read)
        .and_return(::Gitlab::Iam::Lookup::V1::ReadRelationshipsResponse.new(relationships: [relationship]))
    end

    it 'reports no access kept' do
      expect(result.payload).to include(retains_access: false, remains_admin: false)
    end
  end

  context 'when the organization could not be determined' do
    let(:organization) { nil }

    it 'fails without calling IAM', :aggregate_failures do
      expect(result).to be_error
      expect(result.message).to eq('Organization could not be determined.')
      expect(lookup_client).not_to have_received(:read)
    end
  end

  context 'when the organization has no Artifact Registry namespace' do
    let_it_be(:organization) { create(:organization) }
    let_it_be(:member) { create(:user, organization: organization) }

    it 'reports no access kept without calling IAM', :aggregate_failures do
      expect(result.payload).to include(retains_access: false)
      expect(lookup_client).not_to have_received(:read)
    end
  end

  context 'when there is no user' do
    let(:current_user) { nil }

    it 'fails as signed out without calling IAM', :aggregate_failures do
      expect(result).to be_error
      expect(result.reason).to eq(:signed_out)
      expect(lookup_client).not_to have_received(:read)
    end
  end

  context 'when the user is not a member of the organization' do
    let(:current_user) { non_member }

    it 'fails as not found without calling IAM', :aggregate_failures do
      expect(result).to be_error
      expect(result.reason).to eq(:not_found)
      expect(result.message).to eq('The requested resources could not be found.')
      expect(lookup_client).not_to have_received(:read)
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

    it 'fails as unavailable and tracks the error', :aggregate_failures do
      expect(result).to be_error
      expect(result.reason).to eq(:unavailable)
      expect(result.message).to eq('The Artifact Registry service is unavailable.')
      expect(Gitlab::ErrorTracking).to have_received(:track_exception).with(token_error)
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
        allow(lookup_client).to receive(:read)
          .and_raise(Authn::IamService::LookupRelationshipsClient::RequestError.new('x', reason: reason))
      end

      it 'fails with the reason and no payload', :aggregate_failures do
        expect(result).to be_error
        expect(result.reason).to eq(reason)
        expect(result.message).to eq(message)
        expect(result.payload).to be_empty
      end

      context 'when the user is an organization owner' do
        let(:current_user) { owner }

        it 'fails too, with no payload', :aggregate_failures do
          expect(result).to be_error
          expect(result.reason).to eq(reason)
          expect(result.payload).to be_empty
        end
      end
    end
  end
end
