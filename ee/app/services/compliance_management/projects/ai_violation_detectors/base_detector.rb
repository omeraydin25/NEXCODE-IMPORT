# frozen_string_literal: true

module ComplianceManagement
  module Projects
    module AiViolationDetectors
      # Base class for detectors that raise compliance violations from AI audit events.
      #
      # Unlike ViolationDetectors::BaseDetector, the event may exist in ClickHouse only, so the
      # violation points at it by its UUID, its time and its Duo workflow, not by an id.
      class BaseDetector
        attr_reader :project, :control, :audit_event

        class << self
          # @note Cheap, in-memory check on the event alone, so the scheduler only enqueues work
          #   for events that can be violations.
          def candidate?(_audit_event)
            raise Gitlab::AbstractMethodError
          end

          # @note The only `details` keys the scheduler passes on to the job.
          def details_keys
            []
          end

          def details_of(audit_event)
            (audit_event.details || {}).to_h.stringify_keys
          end
        end

        # @note audit_event is an unsaved event rebuilt from the job arguments.
        def initialize(project, control, audit_event)
          @project = project
          @control = control
          @audit_event = audit_event
        end

        def detect_violations
          return unless self.class.candidate?(audit_event) && violation?

          find_or_create_violation
        end

        private

        def violation?
          raise Gitlab::AbstractMethodError
        end

        def details
          @details ||= self.class.details_of(audit_event)
        end

        # @note The unique index on the event and control makes a retried or concurrent job find the
        #   violation another run created instead of adding a second one.
        def find_or_create_violation
          existing_violation || create_violation
        rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid
          existing_violation || raise
        end

        # @note Sets the control the violation was found by, so recording it again on a retry needs no
        #   query per violation to name its control.
        def existing_violation
          ::ComplianceManagement::Projects::ComplianceViolation
            .find_for_ai_audit_event(audit_event.cloud_event_id, control.id)
            &.tap { |violation| violation.compliance_control = control }
        end

        def create_violation
          ::ComplianceManagement::Projects::ComplianceViolation.create!(
            project: project,
            namespace_id: project.namespace_id,
            compliance_control: control,
            audit_event_table_name: :ai_audit_events,
            audit_event_cloud_id: audit_event.cloud_event_id,
            audit_event_created_at: audit_event.created_at,
            workflow_id: audit_event.workflow_id,
            status: :detected
          )
        end
      end
    end
  end
end
