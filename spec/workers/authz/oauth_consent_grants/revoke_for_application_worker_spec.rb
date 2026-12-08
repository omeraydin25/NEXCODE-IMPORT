# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Authz::OauthConsentGrants::RevokeForApplicationWorker, feature_category: :permissions do
  let_it_be(:author) { create(:user) }
  let_it_be(:user) { create(:user) }
  let_it_be(:instance) { Authz::Boundary.for(:instance) }
  let_it_be(:application) do
    create(:oauth_application, :granular, boundary: instance, permissions: :read_member_role)
  end

  let_it_be_with_reload(:outdated_grant) do
    create(:oauth_consent_grant, user: user, application: application,
      boundary: instance, permissions: :create_member_role)
  end

  let_it_be_with_reload(:current_grant) do
    create(:oauth_consent_grant, application: application, boundary: instance, permissions: :read_member_role)
  end

  let!(:token) { create(:oauth_access_token, :granular, resource_owner: user, application: application) }

  describe '#perform' do
    let(:application_id) { application.id }
    let(:user_id) { author.id }

    it_behaves_like 'an idempotent worker' do
      let(:job_args) { [application_id, user_id] }

      it 'revokes the grants that copy another set than the application declares', :aggregate_failures do
        outdated_grant_id = outdated_grant.id

        perform_idempotent_work

        expect(Authz::OauthConsentGrant.exists?(outdated_grant_id)).to be(false)
        expect(token.reload).to be_revoked
        expect(current_grant.reload).to be_authorized
      end
    end

    it 'records the amending user and the amendment on the audit event' do
      expect(::Gitlab::Audit::Auditor).to receive(:audit).with(hash_including(
        name: 'oauth_consent_grant_revoked',
        author: author,
        scope: user,
        additional_details: hash_including(revocation_source: :application_scopes_amended)
      ))

      described_class.new.perform(application_id, user_id)
    end

    it 'resolves no scopes for an issued token, and the new set after its user consents again', :aggregate_failures do
      expect(token.granular_scopes.map(&:permissions)).to eq([['create_member_role']])

      described_class.new.perform(application_id, user_id)

      expect(OauthAccessToken.find(token.id).granular_scopes).to be_empty

      Authz::OauthConsentGrants::CreateService.new(user: user, application: application).execute
      new_token = create(:oauth_access_token, :granular, resource_owner: user, application: application)

      expect(new_token.granular_scopes.map(&:permissions)).to eq([['read_member_role']])
    end

    it 'logs the number of revoked grants' do
      worker = described_class.new

      expect(worker).to receive(:log_extra_metadata_on_done).with(:revoked_count, 1)
      expect(worker).to receive(:log_extra_metadata_on_done).with(:stopped_after_id, nil)

      worker.perform(application_id, user_id)
    end

    context 'when the service stops at its runtime limit' do
      before do
        stub_const('Authz::OauthConsentGrants::RevokeForApplicationService::BATCH_SIZE', 1)

        allow_next_instance_of(Gitlab::Metrics::RuntimeLimiter) do |runtime_limiter|
          allow(runtime_limiter).to receive(:elapsed_time)
            .and_return(Authz::OauthConsentGrants::RevokeForApplicationService::MAX_RUNTIME)
        end
      end

      it 'continues in a new job after the last grant it looked at', :aggregate_failures do
        outdated_grant_id = outdated_grant.id

        expect(described_class).to receive(:perform_async)
          .with(application_id, user_id, { 'after_id' => outdated_grant_id })

        described_class.new.perform(application_id, user_id)

        expect(Authz::OauthConsentGrant.exists?(outdated_grant_id)).to be(false)
      end
    end

    context 'when continuing after a grant' do
      it 'skips the grants up to it' do
        expect(described_class).not_to receive(:perform_async)

        described_class.new.perform(application_id, user_id, { 'after_id' => outdated_grant.id })

        expect(outdated_grant.reload).to be_authorized
      end
    end

    shared_examples 'does nothing' do
      it 'keeps the grants and tokens', :aggregate_failures do
        expect(Authz::OauthConsentGrants::RevokeForApplicationService).not_to receive(:new)

        described_class.new.perform(application_id, user_id)

        expect(outdated_grant.reload).to be_authorized
        expect(token.reload).not_to be_revoked
      end
    end

    context 'when the amending user no longer exists' do
      let(:user_id) { non_existing_record_id }

      it 'revokes the outdated grants with the ghost user as author', :aggregate_failures do
        ghost = Users::Internal.in_organization(application.organization_id).ghost
        outdated_grant_id = outdated_grant.id

        expect(::Gitlab::Audit::Auditor).to receive(:audit).with(hash_including(author: ghost, scope: user))

        described_class.new.perform(application_id, user_id)

        expect(Authz::OauthConsentGrant.exists?(outdated_grant_id)).to be(false)
        expect(token.reload).to be_revoked
        expect(current_grant.reload).to be_authorized
      end
    end

    context 'when the application no longer exists' do
      let(:application_id) { non_existing_record_id }

      it_behaves_like 'does nothing'
    end

    context 'when the granular_oauth_tokens feature flag was disabled after the amendment' do
      before do
        stub_feature_flags(granular_oauth_tokens: false)
      end

      it_behaves_like 'does nothing'
    end
  end
end
