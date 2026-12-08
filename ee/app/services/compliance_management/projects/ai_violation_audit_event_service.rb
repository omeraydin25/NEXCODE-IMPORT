# frozen_string_literal: true

module ComplianceManagement
  module Projects
    # Records compliance violations raised from AI audit events as AI audit events in the same
    # session, so they show on the session timeline and reach audit event streaming destinations.
    class AiViolationAuditEventService
      # Orders the event just after the tool call it describes.
      EVENT_TIME_OFFSET = 0.001.seconds
      # Keeps the person behind a composite identity on the record, as on the tool call.
      HUMAN_AUTHOR_DETAIL_KEYS = ::Ai::DuoWorkflows::IngestAuditEventsService::RESERVED_HUMAN_AUTHOR_KEYS

      # @note detections pairs each violation with the event it was raised from.
      def initialize(detections)
        @detections = detections
      end

      # @note One write for all the violations, so its storage and streaming lookups run once. The id
      #   and time derive from the violation and its event, so a retried job writes the same events
      #   and storage keeps one copy.
      def execute
        return if detections.empty?

        ::AuditEvents::AiAuditEvents::WriteService.new(audit_events).execute
      end

      private

      attr_reader :detections

      def audit_events
        detections.map { |violation, triggering_event| audit_event(violation, triggering_event) }
      end

      def audit_event(violation, triggering_event)
        ::AuditEvents::AiAuditEvent.new(
          cloud_event_id: event_id(violation),
          event_name: ::AuditEvents::AiAuditEvent::COMPLIANCE_VIOLATION_EVENT_NAME,
          created_at: triggering_event.created_at + EVENT_TIME_OFFSET,
          author_id: triggering_event.author_id,
          project_id: violation.project_id,
          workflow_id: violation.workflow_id,
          ip_address: triggering_event.ip_address,
          details: details(violation, triggering_event)
        )
      end

      def event_id(violation)
        Digest::UUID.uuid_v5(
          ::Gitlab::GlobalAnonymousId.instance_uuid,
          "project_compliance_violation:#{violation.id}"
        )
      end

      def details(violation, triggering_event)
        trigger_details = (triggering_event.details || {}).to_h.stringify_keys

        {
          'compliance_violation_id' => violation.id,
          'compliance_control' => violation.compliance_control.name,
          'compliance_control_id' => violation.compliance_requirements_control_id,
          'tool_name' => trigger_details['tool_name'],
          'approval_source' => trigger_details['approval_source'],
          'triggering_event_id' => triggering_event.cloud_event_id,
          'triggering_event_name' => triggering_event.event_name
        }.merge(trigger_details.slice(*HUMAN_AUTHOR_DETAIL_KEYS)).compact
      end
    end
  end
end
