# frozen_string_literal: true

module ComplianceManagement
  # Raises compliance violations from a project's stored AI audit events.
  #
  # Separate from ComplianceViolationDetectionWorker so AI audit event volume cannot hold up
  # merge request violation detection. The events arrive as attributes, because an event stored
  # in ClickHouse is not readable until the write buffer is flushed.
  class AiAuditEventViolationDetectionWorker
    include ApplicationWorker

    data_consistency :sticky
    feature_category :compliance_management
    idempotent!
    # :throttled, not :low: concurrency_limit buffering counts toward :low's queueing target.
    urgency :throttled
    CONCURRENCY_LIMIT = 30
    concurrency_limit -> { CONCURRENCY_LIMIT }
    defer_on_database_health_signal :gitlab_main, [:project_compliance_violations], 1.minute

    # @note serialized_events are the event attributes ComplianceViolationScheduler passes to the job.
    def perform(project_id, serialized_events)
      return if serialized_events.blank?

      project = Project.find_by_id(project_id)
      return unless project

      log_extra_metadata_on_done(:ai_audit_events_count, serialized_events.size)

      ::ComplianceManagement::Projects::AiViolationDetectionService.new(project, serialized_events).execute
    end
  end
end
