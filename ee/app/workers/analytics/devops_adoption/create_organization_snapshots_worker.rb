# frozen_string_literal: true

module Analytics
  module DevopsAdoption
    # Schedules snapshot updates for the pending enabled namespaces of one organization
    class CreateOrganizationSnapshotsWorker
      include ApplicationWorker

      data_consistency :sticky

      feature_category :devops_reports
      idempotent!

      # The next nightly CreateAllSnapshotsWorker run schedules whatever this job did not.
      sidekiq_options retry: false

      WORKERS_GAP = 5.seconds

      # start_index continues the schedule of the organization jobs enqueued before this one.
      def perform(organization_id, start_index = 0)
        scope = ::Analytics::DevopsAdoption::EnabledNamespace.pending_calculation

        # nil runs instance-wide while devops_adoption_snapshots_per_organization is disabled. Remove it with
        # the flag: https://gitlab.com/gitlab-org/gitlab/-/work_items/636942
        if organization_id
          organization = Organizations::Organization.find_by_id(organization_id)
          return unless organization

          scope = scope.for_organization(organization)
        end

        index = start_index.to_i
        scope.each_batch(of: 100) do |batch|
          batch.pluck_primary_key.each do |enabled_namespace_id|
            CreateSnapshotWorker.perform_in(index * WORKERS_GAP, enabled_namespace_id)
            index += 1
          end
        end
      end
    end
  end
end
