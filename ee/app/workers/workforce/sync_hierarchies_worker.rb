# frozen_string_literal: true

module Workforce
  class SyncHierarchiesWorker
    include ApplicationWorker

    data_consistency :sticky
    feature_category :value_stream_management
    # :throttled, not :low: concurrency_limit buffering counts toward :low's queueing target.
    urgency :throttled
    idempotent!
    # One sync per tenant queued or running, and a trigger during one runs it once more after. A daily sync is
    # deduplicated once it is due, not while it waits, so a manual sync never waits for the tenant's daily slot.
    deduplicate :until_executed, if_deduplicated: :reschedule_once
    worker_has_external_dependencies!
    concurrency_limit -> { 10 }
    defer_on_database_health_signal :gitlab_main_org, %i[workforce_hierarchies workforce_people], 1.minute
    # A failed write converges on retry; after that the next daily sync takes over.
    sidekiq_options retry: 3

    # The run service records the failures it rescues. This covers the others, so the status does not keep
    # showing the outcome of an earlier sync.
    sidekiq_retries_exhausted do |job, _exception|
      Workforce::Hierarchy.find_by_integration_id(job['args'].first)
        &.update!(last_sync_status: :failed, last_sync_failure_reason: :apply_failed)
    end

    # @param integration_id [Integer] id of the Integrations::Workday
    def perform(integration_id)
      integration = Integrations::Workday.find_by_id(integration_id)
      return unless integration

      result = Workforce::Sync::TenantSyncService.new(integration).execute

      if result.success?
        log_run(result.payload)
      else
        log_extra_metadata_on_done(:skipped, result.reason)
      end
    end

    private

    def log_run(payload)
      run = payload[:run]

      log_extra_metadata_on_done(:workforce_hierarchy_id, payload[:hierarchy].id)
      log_extra_metadata_on_done(:sync_outcome, run.success? ? :success : run.reason)
      run.payload.slice(:matched, :unmatched, :defects).each { |key, value| log_extra_metadata_on_done(key, value) }
    end
  end
end
