# frozen_string_literal: true

module IncidentManagement
  module OncallRotations
    class PersistAllRotationsShiftsJob
      include ApplicationWorker

      data_consistency :always
      worker_resource_boundary :cpu

      sidekiq_options retry: 3

      idempotent!
      feature_category :incident_management
      queue_namespace :cronjob

      def perform
        IncidentManagement::OncallRotation.each_batch do |rotations|
          rotations.in_progress.preload(project: :organization).each do |rotation| # rubocop:disable CodeReuse/ActiveRecord, Rails/FindEach -- already batched; preload is specific to this worker
            with_context(organization: rotation.project.organization) do
              IncidentManagement::OncallRotations::PersistShiftsJob.perform_async(rotation.id)
            end
          end
        end
      end
    end
  end
end
