# frozen_string_literal: true

module Security
  module AnalyzersStatus
    class ScanProfileTriggersChangedWorker
      include ApplicationWorker

      idempotent!
      data_consistency :sticky
      feature_category :security_asset_inventories

      def perform(scan_profile_id)
        profile = Security::ScanProfile.find_by_id(scan_profile_id)
        return unless profile

        Security::ScanProfileProject.for_scan_profiles(profile.id)
          .each_batch(of: ScheduleSettingChangedUpdateWorker::BATCH_SIZE) do |batch, index|
          SettingChangedUpdateWorker.perform_in(
            ScheduleSettingChangedUpdateWorker::DELAY * (index - 1), batch.project_ids, profile.scan_type
          )
        end
      end
    end
  end
end
