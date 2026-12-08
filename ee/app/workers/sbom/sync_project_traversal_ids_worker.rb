# frozen_string_literal: true

module Sbom
  class SyncProjectTraversalIdsWorker
    include ApplicationWorker

    idempotent!
    deduplicate :until_executing, including_scheduled: true
    data_consistency :always

    feature_category :dependency_management
    concurrency_limit -> { 25 }
    defer_on_database_health_signal :gitlab_sec, [:sbom_occurrences], 1.minute

    def perform(project_id)
      ::Sbom::SyncTraversalIdsService.execute(project_id)
    end
  end
end
