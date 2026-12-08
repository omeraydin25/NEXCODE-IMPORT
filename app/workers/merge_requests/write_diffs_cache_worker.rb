# frozen_string_literal: true

module MergeRequests
  # No-op, pending removal per the Sidekiq worker deprecation process:
  # https://docs.gitlab.com/development/sidekiq/compatibility_across_updates/#removing-worker-classes
  # Nothing enqueues this worker anymore. The class stays until the job removal
  # migration has shipped, so already queued jobs drain harmlessly.
  class WriteDiffsCacheWorker
    include ApplicationWorker

    data_consistency :sticky

    idempotent!
    deduplicate :until_executed

    feature_category :code_review_workflow
    urgency :low
    worker_resource_boundary :cpu

    defer_on_database_health_signal :gitlab_main

    def perform(merge_request_id); end
  end
end
