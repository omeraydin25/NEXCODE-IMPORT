# frozen_string_literal: true

module Govern
  module PolicyEngine
    # The drift check of one batch of projects. A project that fails with a
    # temporary error is retried in a later job, without the rest of the batch.
    class ProjectBatchSettingsDriftCheckWorker
      include ApplicationWorker

      idempotent!
      deduplicate :until_executed, if_deduplicated: :reschedule_once
      data_consistency :sticky
      feature_category :security_policy_management
      urgency :low
      concurrency_limit -> { 100 }
      defer_on_database_health_signal :gitlab_sec, [:govern_policy_evaluations, :govern_policy_enforcements], 1.minute
      # The daily sweep evaluates the projects again, so a long retry chain adds nothing.
      sidekiq_options retry: 3

      RETRY_DELAY = 1.minute

      # @note With govern_policy_id only the actions of that policy run.
      def perform(organization_id, project_ids, govern_policy_id = nil)
        organization = ::Organizations::Organization.find_by_id(organization_id)
        return unless organization&.policy_store_experiment_available?
        return unless Feature.enabled?(:policy_store_settings_drift_check, organization)

        payload = ProjectBatchSettingsDriftCheckService.new(
          organization: organization, project_ids: project_ids, govern_policy_id: govern_policy_id
        ).execute.payload

        retry_failed(payload[:failed_project_ids], payload[:project_count], organization_id, govern_policy_id)
      end

      private

      # @note Only the failed projects are retried, so the others are not
      #   evaluated twice.
      def retry_failed(failed_ids, project_count, organization_id, govern_policy_id)
        return if failed_ids.empty?

        if failed_ids.size == project_count
          raise EvaluationErrorHandling::EngineUnavailableError, "#{failed_ids.size} projects could not be evaluated"
        end

        self.class.perform_in(RETRY_DELAY, organization_id, failed_ids, govern_policy_id)
      end
    end
  end
end
