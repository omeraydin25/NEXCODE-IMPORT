# frozen_string_literal: true

module Authz
  module OauthConsentGrants
    # Revokes the consent grants of an OAuth application that copy another set of granular scopes
    # than the application declares now, so that their users consent again. Grants that copy the
    # current set stay, which makes a run repeatable.
    class RevokeForApplicationService
      BATCH_SIZE = 100
      MAX_RUNTIME = 3.minutes

      # @param application [Authn::OauthApplication]
      # @param author [User] recorded as the author of every revocation
      # @param revocation_source [Symbol] recorded with every revocation
      # @param after_id [Integer, nil] the grant ID an earlier run stopped at
      def initialize(application:, author:, revocation_source:, after_id: nil)
        @application = application
        @author = author
        @revocation_source = revocation_source
        @after_id = after_id
      end

      # @return [ServiceResponse] with revoked_count, and stopped_after_id when the runtime limit
      #   ended the run and grants may be left
      def execute
        runtime_limiter = Gitlab::Metrics::RuntimeLimiter.new(MAX_RUNTIME)
        revoked_count = 0
        stopped_after_id = nil

        grants.each_batch(of: BATCH_SIZE) do |batch|
          batch_grants = batch.preload_granular_scopes.sort_by(&:id)
          outdated_grants = outdated(batch_grants)

          batch_grants.each do |grant|
            revoked_count += 1 if outdated_grants.include?(grant) && revoke(grant)

            # Checked for every grant, as revoking the tokens of one user can take long
            next unless runtime_limiter.over_time?

            stopped_after_id = grant.id
            break
          end

          break if stopped_after_id
        end

        ServiceResponse.success(payload: { revoked_count: revoked_count, stopped_after_id: stopped_after_id })
      end

      private

      attr_reader :application, :author, :revocation_source, :after_id

      def grants
        grants = Authz::OauthConsentGrant.active.for_application(application.id)

        after_id ? grants.id_greater_than(after_id) : grants
      end

      def outdated(batch_grants)
        # Read for every batch and after its grants, so that a grant is never compared
        # with a set that was declared before the one it copies
        declared_signature = GranularScopes::SetSignature.for(application.granular_scopes.reset)

        outdated_grants = batch_grants.reject do |grant|
          GranularScopes::SetSignature.for(grant.granular_scopes) == declared_signature
        end

        # Only the grants that get revoked need their user
        ActiveRecord::Associations::Preloader.new(records: outdated_grants, associations: :user).call

        outdated_grants
      end

      def revoke(grant)
        response = RevokeService.new(
          user: grant.user, application_id: application.id, grant: grant, application: application,
          author: author, revocation_source: revocation_source
        ).execute

        response.payload[:consent_grant].present?
      end
    end
  end
end
