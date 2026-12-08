# frozen_string_literal: true

module Analytics
  module DevopsAdoption
    # Schedules update of snapshots for all enabled_namespaces, one job per organization
    class CreateAllSnapshotsWorker
      include ApplicationWorker

      data_consistency :sticky

      include CronjobQueue

      feature_category :devops_reports
      idempotent!

      def perform
        unless Feature.enabled?(:devops_adoption_snapshots_per_organization, :instance)
          return CreateOrganizationSnapshotsWorker.new.perform(nil)
        end

        counts = ::Analytics::DevopsAdoption::EnabledNamespace.pending_counts_by_organization
        start_index = 0

        # Only organizations with pending enabled namespaces get a job. Each organization job spaces
        # its own snapshot jobs; the running offset keeps the gap instance-wide.
        Organizations::Organization.id_in(counts.keys).each_batch(of: 100) do |batch|
          organizations_with_offsets = batch.map do |organization|
            offset = start_index
            start_index += counts[organization.id]
            [organization, offset]
          end

          CreateOrganizationSnapshotsWorker.bulk_perform_async_with_contexts(
            organizations_with_offsets,
            arguments_proc: ->((organization, offset)) { [organization.id, offset] },
            context_proc: ->((organization, _offset)) { { organization: organization } }
          )
        end
      end
    end
  end
end
