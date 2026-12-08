# frozen_string_literal: true

module Ai
  module Governance
    # Revokes the chosen credentials of a user and stops their Duo sessions in the group.
    #
    # Checks the Owner and the user again, as either can change after the `aiGovernanceUserAccessRevoke` mutation
    # queues the job.
    # Best effort, with no wrapping transaction: revoked credentials cannot be rolled back,
    # so every step runs, and a failed or unfinished one raises at the end so the job retries.
    class RevokeUserAccessService
      include ::Gitlab::Allowable

      class RevokeIncompleteError < StandardError
        # @return [Array<Hash>] the result of each step
        attr_reader :results

        def initialize(message, results)
          super(message)
          @results = results
        end
      end

      CREDENTIAL_TYPES = %w[oauth_token personal_access_token ssh_key].freeze
      DUO_SESSION = 'duo_session'

      # @param user [User] the user whose credentials are revoked
      # @param credential_types [Array<String>] values of CREDENTIAL_TYPES; others are ignored
      def initialize(user, current_user:, group:, credential_types:)
        @user = user
        @current_user = current_user
        @group = group
        @credential_types = CREDENTIAL_TYPES & Array(credential_types).map(&:to_s)
      end

      # @return [ServiceResponse] an error with reason `:forbidden` when `current_user` cannot revoke in the group,
      #   or with the `UserRevocability#reason` when the user is not revocable
      # @raise [RevokeIncompleteError] when a step raised, reported a failure or did not finish, after every step ran
      def execute
        unless can?(current_user, :revoke_user_credential, group)
          return ServiceResponse.error(message: 'Not allowed to revoke credentials in this group', reason: :forbidden)
        end

        not_revocable_reason = UserRevocability.new(user: user, group: group, current_user: current_user).reason
        if not_revocable_reason
          return ServiceResponse.error(message: 'The user is not revocable by this group', reason: not_revocable_reason)
        end

        results = credential_types.map { |type| run(type) { revoke(type) } }
        # Duo agents use composite tokens owned by the Duo service account, so revoking the user's
        # tokens misses them. Stop them on every revoke, in this group only.
        results << run(DUO_SESSION) { ::Ai::Governance::StopUserDuoSessionsService.new(user: user, group: group).execute }

        failed = failed_types(results)
        raise RevokeIncompleteError.new("Revoke failed for: #{failed.join(', ')}", results) if failed.any?

        ServiceResponse.success(payload: { results: results })
      end

      private

      attr_reader :user, :current_user, :group, :credential_types

      def revoke(type)
        case type
        when 'oauth_token'
          # No follow-up job: a run that hits the time limit is unfinished, and the retry starts it again.
          ::Authn::OauthAccessTokens::RevokeAllForUserService.new(user, current_user: current_user)
            .execute(runtime_limiter: ::Gitlab::Metrics::RuntimeLimiter.new)
        when 'personal_access_token'
          ::Authn::PersonalAccessTokens::RevokeAllForUserService.new(user, current_user: current_user).execute
        when 'ssh_key' then ::Keys::RevokeAllAuthForUserService.new(user: user, current_user: current_user).execute
        end
      end

      def run(type)
        response = yield
        # A paused run succeeds with the state to continue from, but tokens are still live.
        finished = response.success? && response.payload[:state].nil?

        result(type, response.payload[:revoked_count], response.payload[:failed_count], finished)
      rescue StandardError => e
        ::Gitlab::ErrorTracking.track_exception(e, user_id: user.id, group_id: group.id, credential_type: type)

        result(type, 0, 0, false)
      end

      def result(type, revoked, failed, succeeded)
        { 'type' => type, 'revoked_count' => revoked.to_i, 'failed_count' => failed.to_i, 'succeeded' => succeeded }
      end

      def failed_types(results)
        results.filter_map { |result| result['type'] unless result['succeeded'] && result['failed_count'] == 0 }
      end
    end
  end
end
