# frozen_string_literal: true

module ComplianceManagement
  module Projects
    # Raises compliance violations for a project from AI audit events, one per event and control.
    class AiViolationDetectionService
      EVENT_ATTRIBUTES = %w[
        cloud_event_id created_at event_name author_id project_id workflow_id ip_address details
      ].freeze

      VIOLATIONS_COUNTER = Gitlab::Metrics.counter(
        :gitlab_ai_compliance_violations_detected_total,
        'Compliance violations raised from AI audit events; a retried job does not count them again'
      )

      # Separate from the scheduler's skips: these events were already counted as scheduled.
      SKIPPED_COUNTER = Gitlab::Metrics.counter(
        :gitlab_ai_compliance_violation_detection_job_skipped_total,
        'Scheduled AI audit events the violation detection job skipped, by reason'
      )

      # @note serialized_events are the event attributes ComplianceViolationScheduler passes to the job.
      def initialize(project, serialized_events)
        @project = project
        @serialized_events = serialized_events
      end

      # @note Every detector runs even when one fails, then the first error is raised so Sidekiq
      #   retries the job. A retry creates no violation twice, and records existing ones again so a
      #   failed run cannot lose their event, which storage keeps once.
      def execute
        return unless ::Feature.enabled?(:ai_compliance_violation_detection, project.root_ancestor)
        return unless project.licensed_feature_available?(:project_level_compliance_violations_report)
        return if skipped_without_matching_control?

        results = audit_events.flat_map { |audit_event| detect_violations(audit_event) }
        errors, detections = results.partition { |result| result.is_a?(StandardError) }
        ::ComplianceManagement::Projects::AiViolationAuditEventService.new(detections).execute

        raise errors.first if errors.any?
      end

      private

      attr_reader :project, :serialized_events

      # @note Each result is a [violation, audit_event] detection or the error a detector raised.
      def detect_violations(audit_event)
        detectors_for(audit_event).flat_map do |detector_class, controls|
          controls.filter_map do |control|
            detect_violation(detector_class, control, audit_event)
          rescue StandardError => e
            ::Gitlab::ErrorTracking.track_exception(
              e, project_id: project.id, control_id: control.id, cloud_event_id: audit_event.cloud_event_id
            )
            e
          end
        end
      end

      def detect_violation(detector_class, control, audit_event)
        violation = detector_class.new(project, control, audit_event).detect_violations
        return unless violation

        VIOLATIONS_COUNTER.increment(control: control.name) if violation.previously_new_record?
        [violation, audit_event]
      end

      def detectors_for(audit_event)
        control_names = ::Gitlab::Audit::Type::Definition.get(audit_event.event_name)&.compliance_controls

        Array(control_names).each_with_object({}) do |name, detectors|
          detector_class = AiViolationDetectors::Registry.detector_for(name)
          controls = controls_by_name[name]
          next unless detector_class && controls

          detectors[detector_class] = controls
        end
      end

      def audit_events
        @audit_events ||= serialized_events.map do |attributes|
          ::AuditEvents::AiAuditEvent.new(attributes.to_h.stringify_keys.slice(*EVENT_ATTRIBUTES))
        end
      end

      # @note A project can have several frameworks, each with its own control of the same name.
      def skipped_without_matching_control?
        return false if controls_by_name.keys.intersect?(event_control_names)

        reason = csp_controls_only? ? :csp_framework_controls_only : :no_matching_control
        SKIPPED_COUNTER.increment({ reason: reason }, serialized_events.size)
        true
      end

      def event_control_names
        @event_control_names ||= audit_events.flat_map do |audit_event|
          Array(::Gitlab::Audit::Type::Definition.get(audit_event.event_name)&.compliance_controls)
        end.uniq
      end

      def project_controls
        @project_controls ||= Array(
          ::ComplianceManagement::ComplianceFramework::ComplianceRequirementsControl
            .grouped_by_project([project.id])[project.id]
        ).select(&:internal?)
      end

      # @note A violation can only use a control of the project's top-level group, which
      #   ComplianceViolation validates, so controls from a CSP framework are left out.
      def controls_by_name
        @controls_by_name ||= project_controls.select { |control| own_control?(control) }.group_by(&:name)
      end

      def csp_controls_only?
        project_controls.any? { |control| !own_control?(control) && event_control_names.include?(control.name) }
      end

      def own_control?(control)
        control.namespace_id == root_namespace_id
      end

      def root_namespace_id
        @root_namespace_id ||= project.root_namespace.id
      end
    end
  end
end
