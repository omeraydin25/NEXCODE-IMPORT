# frozen_string_literal: true

module IncidentManagement
  module PendingEscalations
    class ScheduleCheckCronWorker
      include ApplicationWorker

      data_consistency :always
      include CronjobQueue

      idempotent!
      feature_category :incident_management

      def perform
        ::IncidentManagement::PendingEscalations::Alert.processable.each_batch do |relation|
          schedule_checks(
            ::IncidentManagement::PendingEscalations::AlertCheckWorker,
            relation.preload(alert: { project: :organization }) # rubocop:disable CodeReuse/ActiveRecord -- preload is specific to this worker
          )
        end

        ::IncidentManagement::PendingEscalations::Issue.processable.each_batch do |relation|
          schedule_checks(
            ::IncidentManagement::PendingEscalations::IssueCheckWorker,
            relation.preload(issue: { project: :organization }) # rubocop:disable CodeReuse/ActiveRecord -- preload is specific to this worker
          )
        end
      end

      private

      def schedule_checks(worker, escalations)
        worker.bulk_perform_async_with_contexts(
          escalations,
          arguments_proc: ->(escalation) { escalation.id },
          context_proc: ->(escalation) { { organization: escalation.project.organization } }
        )
      end
    end
  end
end
