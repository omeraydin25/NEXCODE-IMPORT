# frozen_string_literal: true

module Govern
  module PolicyEngine
    # The drift check of one top-level group and its subgroups.
    class GroupSettingsDriftCheckWorker
      include ApplicationWorker

      idempotent!
      deduplicate :until_executed, if_deduplicated: :reschedule_once
      data_consistency :sticky
      feature_category :security_policy_management
      urgency :low
      concurrency_limit -> { 25 }
      defer_on_database_health_signal :gitlab_sec, [:govern_policies], 1.minute
      # The daily sweep schedules the group again, so a long retry chain adds nothing.
      sidekiq_options retry: 3

      RETRY_DELAY = 1.minute

      PoliciesNotScheduledError = Class.new(StandardError)

      # @note With govern_policy_id only the actions of that policy run.
      # @note policy_ids decide what runs. group_id is not a scope: it only has to exist.
      def perform(organization_id, group_id, policy_ids, govern_policy_id = nil)
        organization = ::Organizations::Organization.find_by_id(organization_id)
        return unless organization&.policy_store_experiment_available?
        return unless Feature.enabled?(:policy_store_settings_drift_check, organization)
        return unless ::Group.in_organization(organization).id_in(group_id).exists?

        result = GroupSettingsDriftCheckService.new(
          organization: organization, policy_ids: policy_ids, govern_policy_id: govern_policy_id
        ).execute.payload

        retry_failed(result, organization_id, group_id, govern_policy_id)
      end

      private

      # @note Only the failed policies are retried. A project they share with a policy that
      #   was scheduled is enqueued again, which the batch job tolerates.
      def retry_failed(result, organization_id, group_id, govern_policy_id)
        failed_ids = result[:failed_policy_ids]
        return if failed_ids.empty?

        if failed_ids.size == result[:attempted_count]
          raise PoliciesNotScheduledError.new("policies not scheduled: #{failed_ids.join(', ')}"),
            cause: result[:last_error]
        end

        self.class.perform_in(RETRY_DELAY, organization_id, group_id, failed_ids, govern_policy_id)
      end
    end
  end
end
