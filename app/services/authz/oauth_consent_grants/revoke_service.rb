# frozen_string_literal: true

module Authz
  module OauthConsentGrants
    class RevokeService
      # @param user [User] whose consent is revoked
      # @param application_id [Integer, String]
      # @param grant [Authz::OauthConsentGrant, nil] revoke this grant instead of the user's
      #   current one; nothing happens when a newer consent has replaced it
      # @param author [User] who revokes the consent, when not the user themself
      # @param revocation_source [Symbol, nil] why the consent is revoked, when not by the user
      # @param application [Authn::OauthApplication, nil] the loaded application, to spare a query per grant
      def initialize(user:, application_id:, grant: nil, author: user, revocation_source: nil, application: nil)
        @user = user
        @application_id = application_id
        @grant = grant
        @author = author
        @revocation_source = revocation_source
        @application = application
      end

      def execute
        revoked_grant = nil
        revoked_at = nil

        Authz::OauthConsentGrant.transaction do
          # Locked, so that a consent replacing the grant has either removed it or waits for this
          revoked_grant = active_grants.lock_for_update.first
          next unless revoked_grant

          # Loaded for the audit event before the delete cascades to the copied scopes.
          revoked_grant.granular_scopes.load
          revoked_grant.application = application if application

          revoked_grant.destroy!
          revoked_at = Time.current
        end

        return ServiceResponse.success(payload: { consent_grant: nil }) unless revoked_grant

        audit(revoked_grant)

        # After the commit, so that the grant lock is not held while a user with many tokens is revoked.
        # Granular tokens lose their access with the grant already.
        Authn::OauthApplication.revoke_tokens_and_grants_created_before(revoked_grant.application_id, user, revoked_at)

        ServiceResponse.success(payload: { consent_grant: revoked_grant })
      end

      private

      attr_reader :user, :application_id, :grant, :author, :revocation_source, :application

      def active_grants
        grants = Authz::OauthConsentGrant.active.for_user_and_application(user.id, application_id)

        grant ? grants.id_in(grant.id) : grants
      end

      def audit(grant)
        ::Gitlab::Audit::Auditor.audit(
          name: 'oauth_consent_grant_revoked',
          author: author,
          scope: user,
          target: grant,
          target_details: grant.application.name,
          message: 'Consent for an OAuth application was revoked.',
          additional_details: audit_details(grant)
        )
      end

      def audit_details(grant)
        details = {
          application_id: grant.application_id,
          application_name: grant.application.name,
          application_owner_type: grant.application.owner_type,
          application_owner_id: grant.application.owner_id,
          source: grant.source,
          granular_scopes: grant.granular_scopes.map { |scope| scope.slice(:access, :namespace_id, :permissions) }
        }
        details[:revocation_source] = revocation_source if revocation_source
        details
      end
    end
  end
end
