# frozen_string_literal: true

module Authz
  module OauthConsentGrants
    # Runs after an OAuth application's declared granular scopes were amended.
    class RevokeForApplicationWorker
      include ApplicationWorker

      idempotent!
      deduplicate :until_executing
      data_consistency :sticky
      feature_category :permissions
      concurrency_limit -> { 10 }
      defer_on_database_health_signal :gitlab_main_org,
        [:oauth_consent_grants, :oauth_access_tokens, :oauth_access_grants], 5.minutes

      REVOCATION_SOURCE = :application_scopes_amended

      # @param application_id [Integer]
      # @param user_id [Integer] the user who amended the declared set, recorded as the author
      # @param params [Hash] 'after_id' is the grant ID the previous job stopped at
      def perform(application_id, user_id, params = {})
        application = Authn::OauthApplication.find_by_id(application_id)
        return unless application

        user = User.find_by_id(user_id)
        # The declaring service checked the flag for this user before it enqueued the job, so a
        # deleted user still revokes, with the ghost user as author
        return if user && Feature.disabled?(:granular_oauth_tokens, user)

        author = user || Users::Internal.in_organization(application.organization_id).ghost

        response = RevokeForApplicationService.new(
          application: application, author: author, revocation_source: REVOCATION_SOURCE,
          after_id: params['after_id']
        ).execute

        stopped_after_id = response.payload[:stopped_after_id]
        log_extra_metadata_on_done(:revoked_count, response.payload[:revoked_count])
        log_extra_metadata_on_done(:stopped_after_id, stopped_after_id)

        self.class.perform_async(application_id, user_id, { 'after_id' => stopped_after_id }) if stopped_after_id
      end
    end
  end
end
