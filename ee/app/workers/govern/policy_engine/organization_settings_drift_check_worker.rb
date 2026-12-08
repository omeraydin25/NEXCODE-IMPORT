# frozen_string_literal: true

module Govern
  module PolicyEngine
    # The drift check of one organization. Fans out one job per top-level group,
    # or enqueues the project batches itself for an organization-wide policy.
    class OrganizationSettingsDriftCheckWorker
      include ApplicationWorker

      idempotent!
      deduplicate :until_executed, if_deduplicated: :reschedule_once
      data_consistency :sticky
      feature_category :security_policy_management
      urgency :low
      defer_on_database_health_signal :gitlab_sec, [:govern_policies], 1.minute
      # The daily sweep runs the organization again, so a long retry chain adds nothing.
      sidekiq_options retry: 3

      FULL_RUN_LEASE_KEY = 'govern:policy_engine:settings_drift_check:full_run:%d'
      FULL_RUN_LEASE_TIMEOUT = 1.hour
      RETRY_DELAY = 1.minute

      # Raised when a targeted run could not schedule its policy, so that Sidekiq retries the job.
      PolicyNotScheduledError = Class.new(StandardError)

      # @note The daily sweep holds this from enqueueing the full run until that run
      #   starts, so a targeted run in between can leave its policy to the full run.
      # @param organization_id [Integer]
      # @return [Gitlab::ExclusiveLease]
      def self.full_run_lease(organization_id)
        ::Gitlab::ExclusiveLease.new(format(FULL_RUN_LEASE_KEY, organization_id), timeout: FULL_RUN_LEASE_TIMEOUT)
      end

      def perform(organization_id, govern_policy_id = nil)
        # Release the sweep's lease first, so an early return below doesn't leave it held.
        release_full_run_lease(organization_id) unless govern_policy_id

        organization = ::Organizations::Organization.find_by_id(organization_id)
        return unless organization&.policy_store_experiment_available?
        return unless Feature.enabled?(:policy_store_settings_drift_check, organization)
        return if govern_policy_id && self.class.full_run_lease(organization_id).exists?

        failed_ids = OrganizationSettingsDriftCheckService.new(
          organization: organization, govern_policy_id: govern_policy_id
        ).execute.payload[:failed_policy_ids]

        retry_failed(failed_ids, organization, govern_policy_id)
      end

      private

      # @note Each failed policy gets its own targeted run. A project it shares with a policy
      #   that was scheduled is enqueued again, which the batch job tolerates.
      def retry_failed(failed_ids, organization, govern_policy_id)
        return if failed_ids.empty?
        raise PolicyNotScheduledError, "policy #{govern_policy_id} could not be scheduled" if govern_policy_id

        self.class.bulk_perform_in_with_contexts(
          RETRY_DELAY, failed_ids,
          arguments_proc: ->(policy_id) { [organization.id, policy_id] },
          context_proc: ->(_) { { organization: organization } }
        )
      end

      # @note Released before the policies are read, so a policy changed during the
      #   full run still gets its own targeted run.
      # @param organization_id [Integer]
      # @return [void]
      def release_full_run_lease(organization_id)
        key = format(FULL_RUN_LEASE_KEY, organization_id)

        ::Gitlab::ExclusiveLease.cancel(key, ::Gitlab::ExclusiveLease.get_uuid(key))
      end
    end
  end
end
