# frozen_string_literal: true

module ArtifactRegistry
  # Lifts the usage-limit block of every limit-blocked namespace that CustomersDot allows again.
  class UsageLimitLiftSweepWorker
    include ApplicationWorker
    include CronjobQueue # rubocop:disable Scalability/CronWorkerContext -- the sweep spans every organization

    data_consistency :sticky
    feature_category :artifact_registry
    urgency :low
    worker_has_external_dependencies!
    idempotent!
    # Longer than any realistic sweep, so a sweep that outlasts its interval drops the next tick.
    deduplicate :until_executed, ttl: 30.minutes
    defer_on_database_health_signal :gitlab_main_org, [:artifact_registry_namespace_mappings], 1.minute

    def perform
      return unless Feature.enabled?(:artifact_registry_billing_state_crons, :instance, type: :ops)
      return unless gitlab_com? ? rollout_started? : instance_terms_block_applies?

      result = BillingStateDriverService.new(mode: :sweep).execute
      log_hash_metadata_on_done(result.payload[:counts])
    end

    private

    def gitlab_com?
      ::Gitlab::Saas.feature_available?(:gitlab_com_subscriptions)
    end

    # @note Only a connected instance resolves; the run lifts the blocks of one that is not.
    def instance_terms_block_applies?
      Feature.enabled?(:artifact_registry_instance_terms_block, :instance, type: :ops) &&
        !!::License.current&.online_cloud_license?
    end

    # @note The sweep acts only on organizations with the usage-limit flag on, so the gate closes
    #   while that flag is off everywhere.
    def rollout_started?
      # rubocop:disable Gitlab/AvoidFeatureGet -- read-only; true while the usage-limit flag is on for any organization
      !::Feature.get(:artifact_registry_usage_limit_block).off?
      # rubocop:enable Gitlab/AvoidFeatureGet
    end
  end
end
