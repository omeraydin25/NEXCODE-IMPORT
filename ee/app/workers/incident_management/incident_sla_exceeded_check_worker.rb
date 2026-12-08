# frozen_string_literal: true

module IncidentManagement
  class IncidentSlaExceededCheckWorker
    include ApplicationWorker

    data_consistency :always
    worker_resource_boundary :cpu

    include CronjobQueue

    idempotent!
    feature_category :incident_management

    def perform
      iterator = Gitlab::Pagination::Keyset::Iterator.new(scope: IssuableSla.exceeded)

      iterator.each_batch(of: 1000) do |records|
        records.preload(issue: { project: :organization }).each do |incident_sla| # rubocop:disable CodeReuse/ActiveRecord, Rails/FindEach -- already batched; preload is specific to this worker
          with_context(organization: incident_sla.issue.project.organization) do
            ApplyIncidentSlaExceededLabelWorker.perform_async(incident_sla.issue_id)
          end
        end
      end
    end
  end
end
