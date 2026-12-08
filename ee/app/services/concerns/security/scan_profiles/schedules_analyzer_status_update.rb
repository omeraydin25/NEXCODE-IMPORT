# frozen_string_literal: true

module Security
  module ScanProfiles
    module SchedulesAnalyzerStatusUpdate
      private

      def schedule_analyzer_status_update(profile, old_trigger_types, new_trigger_types)
        return unless profile.secret_detection?
        return if status_trigger_groups(old_trigger_types) == status_trigger_groups(new_trigger_types)

        Security::AnalyzersStatus::ScanProfileTriggersChangedWorker.perform_async(profile.id)
      end

      def status_trigger_groups(trigger_types)
        [
          trigger_types.intersect?(Security::ScanProfileTrigger::PUSH_RELATED_TRIGGER_TYPE),
          trigger_types.intersect?(Security::ScanProfileTrigger::PIPELINE_RELATED_TRIGGER_TYPE)
        ]
      end
    end
  end
end
