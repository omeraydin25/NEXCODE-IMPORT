# frozen_string_literal: true

module AuditEvents
  module AiAuditEvents
    # Enqueues compliance violation detection for stored AI audit events that can be violations.
    #
    # Only Duo Agent Platform events (those with a workflow) in a project are checked. Most events
    # are dropped by in-memory checks, and only candidates in a project with detection on and
    # licensed cost a job. The worker, which retries, checks the project's controls.
    class ComplianceViolationScheduler
      EVENT_ATTRIBUTES = %w[cloud_event_id event_name author_id project_id workflow_id].freeze

      SKIPPED_COUNTER = Gitlab::Metrics.counter(
        :gitlab_ai_compliance_violation_detection_skipped_total,
        'AI audit event candidates for violation detection that were not scheduled, by reason'
      )

      SCHEDULED_COUNTER = Gitlab::Metrics.counter(
        :gitlab_ai_compliance_violation_detection_scheduled_total,
        'AI audit events scheduled for compliance violation detection'
      )

      def initialize(audit_events)
        @audit_events = audit_events
      end

      def execute
        audit_events.select { |audit_event| candidate?(audit_event) }
          .group_by(&:project_id)
          .each { |project_id, candidates| schedule(project_id, candidates) }
      end

      private

      attr_reader :audit_events

      def candidate?(audit_event)
        return false unless audit_event.project_id && audit_event.workflow_id
        return false unless ::Gitlab::UUID.uuid?(audit_event.cloud_event_id.to_s)
        return false unless audit_event.created_at

        detectors = ::ComplianceManagement::Projects::AiViolationDetectors::Registry
          .detectors_for(compliance_controls(audit_event.event_name))

        detectors.any? { |detector| detector.candidate?(audit_event) }
      end

      def schedule(project_id, candidates)
        project = Project.find_by_id(project_id)
        reason = skip_reason(project)

        if reason
          SKIPPED_COUNTER.increment({ reason: reason }, candidates.size)
          return
        end

        ::Gitlab::ApplicationContext.with_context(project: project) do
          ::ComplianceManagement::AiAuditEventViolationDetectionWorker.perform_async(
            project.id, candidates.map { |audit_event| job_attributes(audit_event) }
          )
        end

        SCHEDULED_COUNTER.increment({}, candidates.size)
      end

      def skip_reason(project)
        return :project_not_found unless project
        return :feature_flag_disabled unless detection_enabled?(project)

        :unlicensed unless project.licensed_feature_available?(:project_level_compliance_violations_report)
      end

      def detection_enabled?(project)
        ::Feature.enabled?(:ai_compliance_violation_detection, project.root_ancestor)
      end

      def compliance_controls(event_name)
        @compliance_controls ||= {}
        @compliance_controls.fetch(event_name) do
          @compliance_controls[event_name] =
            Array(::Gitlab::Audit::Type::Definition.get(event_name)&.compliance_controls)
        end
      end

      # @note Sidekiq accepts only native JSON types. `created_at` keeps microseconds, because the
      #   violation records the event's exact time to find it again.
      def job_attributes(audit_event)
        audit_event.attributes.slice(*EVENT_ATTRIBUTES).merge(
          'created_at' => audit_event.created_at.utc.iso8601(6),
          'ip_address' => audit_event.ip_address&.to_s,
          'details' => details_for_detection(audit_event)
        )
      end

      def details_for_detection(audit_event)
        keys = ::ComplianceManagement::Projects::AiViolationDetectors::Registry.details_keys |
          ::ComplianceManagement::Projects::AiViolationAuditEventService::HUMAN_AUTHOR_DETAIL_KEYS

        (audit_event.details || {}).to_h.stringify_keys.slice(*keys).as_json
      end
    end
  end
end
