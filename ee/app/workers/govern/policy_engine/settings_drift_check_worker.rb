# frozen_string_literal: true

module Govern
  module PolicyEngine
    # The daily sweep. Enqueues one OrganizationSettingsDriftCheckWorker job per
    # organization, so each organization runs with retries and its own context.
    # The organization job reads the policies and does nothing without one.
    class SettingsDriftCheckWorker
      include ApplicationWorker
      include CronjobQueue

      idempotent!
      data_consistency :sticky
      feature_category :security_policy_management
      urgency :low
      defer_on_database_health_signal :gitlab_sec, [:govern_policies], 1.minute

      ORGANIZATION_BATCH = 100

      def perform
        return unless ::Gitlab::CurrentSettings.policy_store_experiment_enabled?
        return unless ::License.feature_available?(:security_orchestration_policies)

        each_organization_batch do |organizations|
          enabled = organizations.select do |organization|
            Feature.enabled?(:policy_store_settings_drift_check, organization) &&
              organization.policy_store_experiment_available?
          end
          next if enabled.empty?

          enqueue_full_runs(enabled)
        end
      end

      private

      def enqueue_full_runs(organizations)
        leases = organizations.map { |org| OrganizationSettingsDriftCheckWorker.full_run_lease(org.id) }
        leases.each(&:try_obtain)

        OrganizationSettingsDriftCheckWorker.bulk_perform_async_with_contexts(
          organizations,
          arguments_proc: ->(organization) { [organization.id] },
          context_proc: ->(organization) { { organization: organization } }
        )
      rescue StandardError
        # No full run was queued to release these, and a held lease makes targeted runs skip.
        leases.each(&:cancel)
        raise
      end

      # @note Every organization is visited, since a root group can opt in without its organization.
      # @todo Replace the walk with the store's organization lookup,
      #   https://gitlab.com/gitlab-org/gitlab/-/issues/636712
      # @yieldparam organizations [Array<Organizations::Organization>]
      def each_organization_batch
        ::Organizations::Organization.each_batch(of: ORGANIZATION_BATCH) do |batch|
          yield batch.to_a
        end
      end
    end
  end
end
