# frozen_string_literal: true

module Organizations
  module LinkedGroups
    class BackfillUsersWorker
      include ApplicationWorker

      data_consistency :sticky
      idempotent!
      deduplicate :until_executed, including_scheduled: true

      feature_category :organization
      urgency :low

      defer_on_database_health_signal :gitlab_main, [:members, :organization_users], 1.minute

      def perform(organization_id)
        organization = ::Organizations::Organization.find_by_id(organization_id)
        return unless organization

        BackfillUsersService.new(organization).execute
      end
    end
  end
end
