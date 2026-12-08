# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Authz::OauthConsentGrants::RevokeForApplicationService, :aggregate_failures,
  feature_category: :permissions do
  let_it_be(:author) { create(:user) }
  let_it_be(:group) { create(:group) }
  let_it_be(:instance) { Authz::Boundary.for(:instance) }
  let_it_be_with_reload(:application) do
    create(:oauth_application, :granular, boundary: instance, permissions: :read_member_role)
  end

  let_it_be_with_reload(:other_permissions_grant) do
    create(:oauth_consent_grant, application: application, boundary: instance, permissions: :create_member_role)
  end

  let_it_be_with_reload(:other_boundary_grant) do
    create(:oauth_consent_grant, application: application, boundary: Authz::Boundary.for(group),
      permissions: :read_group)
  end

  let_it_be_with_reload(:current_grant) do
    create(:oauth_consent_grant, application: application, boundary: instance, permissions: :read_member_role)
  end

  let(:after_id) { nil }
  let(:service) do
    described_class.new(
      application: application, author: author, revocation_source: :application_scopes_amended, after_id: after_id
    )
  end

  subject(:response) { service.execute }

  def token_for(grant)
    create(:oauth_access_token, :granular, resource_owner: grant.user, application: grant.application)
  end

  def code_for(grant)
    create(:oauth_access_grant, resource_owner_id: grant.user_id, application: grant.application,
      organization: grant.user.organization)
  end

  def active_grant_ids
    Authz::OauthConsentGrant.active.for_application(application.id).ids
  end

  it 'revokes the grants that copy another set, with the tokens and codes of their users' do
    tokens = [other_permissions_grant, other_boundary_grant].map { |grant| token_for(grant) }
    code = code_for(other_permissions_grant)

    expect(response).to be_success
    expect(response.payload).to eq(revoked_count: 2, stopped_after_id: nil)

    expect(active_grant_ids).to contain_exactly(current_grant.id)
    expect(tokens.each(&:reload)).to all(be_revoked)
    expect(code.reload).to be_revoked
  end

  it 'keeps the grants that copy the declared set, with the tokens and codes of their users' do
    token = token_for(current_grant)
    code = code_for(current_grant)

    response

    expect(current_grant.reload).to be_authorized
    expect(token.reload).not_to be_revoked
    expect(code.reload).not_to be_revoked
  end

  it 'leaves per-session grants, revoked grants and other applications untouched' do
    duo_session_grant = create(:oauth_consent_grant, application: application, source: :duo_session,
      boundary: instance, permissions: :create_member_role)
    revoked_grant = create(:oauth_consent_grant, :revoked, application: application,
      boundary: instance, permissions: :create_member_role)
    other_application_grant = create(:oauth_consent_grant, boundary: instance, permissions: :create_member_role)
    other_application_token = token_for(other_application_grant)

    expect(response.payload[:revoked_count]).to eq(2)

    expect(duo_session_grant.reload).to be_authorized
    expect(revoked_grant.reload).to be_revoked
    expect(other_application_grant.reload).to be_authorized
    expect(other_application_token.reload).not_to be_revoked
  end

  it 'emits one audit event per revoked grant, authored by the given user' do
    [other_permissions_grant, other_boundary_grant].each do |grant|
      expect(::Gitlab::Audit::Auditor).to receive(:audit).with(hash_including(
        name: 'oauth_consent_grant_revoked',
        author: author,
        scope: grant.user,
        target: grant,
        additional_details: hash_including(revocation_source: :application_scopes_amended)
      ))
    end

    response
  end

  context 'when the application no longer declares a set' do
    before do
      Authz::OauthApplicationGranularScope.where(application: application).delete_all
    end

    it 'revokes every active grant' do
      expect(response.payload[:revoked_count]).to eq(3)
      expect(active_grant_ids).to be_empty
    end
  end

  context 'when a newer consent replaces a grant after it was selected' do
    let(:user) { other_permissions_grant.user }
    let!(:token) { token_for(other_permissions_grant) }

    before do
      allow(Authz::OauthConsentGrants::RevokeService).to receive(:new).and_wrap_original do |original, **args|
        if args[:grant] == other_permissions_grant
          other_permissions_grant.destroy!
          create(:oauth_consent_grant, user: user, application: application,
            boundary: instance, permissions: :read_member_role)
        end

        original.call(**args)
      end
    end

    it 'keeps the new grant and the tokens of its user' do
      expect(response.payload[:revoked_count]).to eq(1)

      expect(Authz::OauthConsentGrant.active_for_user_and_application(user.id, application.id)).to be_present
      expect(token.reload).not_to be_revoked
    end
  end

  context 'when the declared set is amended during the run' do
    before do
      stub_const("#{described_class}::BATCH_SIZE", 1)

      # During the first batch, the application declares the set the second grant copies.
      # Amended through another record, as another process would.
      allow(Authz::OauthConsentGrants::RevokeService).to receive(:new).and_wrap_original do |original, **args|
        Authz::OauthApplicationGranularScope.find_by!(application_id: application.id).granular_scope
          .update!(namespace: group, access: :selected_memberships, permissions: [:read_group])

        original.call(**args)
      end
    end

    it 'compares the later grants with the amended set' do
      expect(response.payload[:revoked_count]).to eq(2)
      expect(active_grant_ids).to contain_exactly(other_boundary_grant.id)
    end
  end

  context 'when the grants it looks at copy the declared set' do
    let(:after_id) { other_boundary_grant.id }

    it 'does not load their users' do
      queries = ActiveRecord::QueryRecorder.new { response }

      expect(response.payload[:revoked_count]).to eq(0)
      expect(queries.log.grep(/FROM "users"/)).to be_empty
    end
  end

  context 'when the runtime limit is reached' do
    before do
      allow_next_instance_of(Gitlab::Metrics::RuntimeLimiter) do |runtime_limiter|
        allow(runtime_limiter).to receive(:elapsed_time).and_return(described_class::MAX_RUNTIME)
      end
    end

    it 'stops after the grant, inside a batch, and returns the grant ID to continue from' do
      first_grant_id = other_permissions_grant.id

      expect(response.payload).to eq(revoked_count: 1, stopped_after_id: first_grant_id)
      expect(active_grant_ids).to contain_exactly(other_boundary_grant.id, current_grant.id)
    end

    context 'when the grant it stops at copies the declared set' do
      let(:after_id) { other_boundary_grant.id }

      it 'returns the ID of that grant' do
        expect(response.payload).to eq(revoked_count: 0, stopped_after_id: current_grant.id)
      end
    end
  end

  context 'when continuing from a grant ID' do
    let(:after_id) { other_permissions_grant.id }

    it 'only looks at the grants after it' do
      expect(response.payload).to eq(revoked_count: 1, stopped_after_id: nil)
      expect(active_grant_ids).to contain_exactly(other_permissions_grant.id, current_grant.id)
    end
  end
end
