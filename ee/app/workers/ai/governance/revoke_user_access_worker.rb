# frozen_string_literal: true

module Ai
  module Governance
    # Queued by the `aiGovernanceUserAccessRevoke` mutation, which authorizes the Owner.
    # Not deferred on database health: a revoke is a security response and should not wait.
    class RevokeUserAccessWorker # rubocop:disable Sidekiq/EnforceDatabaseHealthSignalDeferral -- see above
      include ApplicationWorker

      feature_category :ai_governance
      data_consistency :sticky
      urgency :low
      idempotent!
      # On the full arguments: a double click runs once, a request for other credential types still runs.
      deduplicate :until_executed
      concurrency_limit -> { 20 }
      # The Owner learns of a failed revoke only when retries run out, so they run out in minutes, not weeks.
      sidekiq_options retry: 3

      sidekiq_retries_exhausted do |job, exception|
        params = job['args'].first

        ::Gitlab::ErrorTracking.track_exception(
          exception,
          group_id: params['group_id'],
          user_id: params['user_id'],
          credential_types: params['credential_types'],
          results: exception.try(:results)
        )
      end

      # @param params [Hash] 'group_id', 'user_id', 'current_user_id', 'credential_types', 'session_id', 'reason'
      #   'session_id' and 'reason' are not read yet; the email and audit event will use them:
      #   https://gitlab.com/gitlab-org/gitlab/-/work_items/642304
      def perform(params)
        group = ::Group.find_by_id(params['group_id'])
        user = ::User.find_by_id(params['user_id'])
        current_user = ::User.find_by_id(params['current_user_id'])
        return unless group && user && current_user

        response = ::Ai::Governance::RevokeUserAccessService.new(
          user, current_user: current_user, group: group, credential_types: params['credential_types']
        ).execute

        if response.success?
          log_extra_metadata_on_done(:results, response.payload[:results])
        else
          log_extra_metadata_on_done(:error_reason, response.reason)
        end
      rescue ::Ai::Governance::RevokeUserAccessService::RevokeIncompleteError => e
        log_extra_metadata_on_done(:results, e.results)
        raise
      end
    end
  end
end
