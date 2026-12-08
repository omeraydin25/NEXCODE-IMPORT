# frozen_string_literal: true

module Vulnerabilities
  # Re-indexes the vulnerabilities linked to a merged merge request, so their
  # `merge_request_statuses` entry moves from `<source>:created` to `<source>:merged`.
  class ReindexLinkedVulnerabilitiesOnMergeWorker
    include Gitlab::EventStore::Subscriber

    BATCH_SIZE = 100

    data_consistency :delayed
    urgency :low
    idempotent!
    concurrency_limit -> { 200 }
    defer_on_database_health_signal :gitlab_sec, [:vulnerability_merge_request_links, :vulnerability_reads], 1.minute

    feature_category :vulnerability_management

    # @note Called from the subscription's `if:` lambda, so merges without links queue no job.
    def self.dispatch?(event)
      ::Vulnerabilities::MergeRequestLink.by_merge_request(event.data[:merge_request_id]).exists?
    end

    def handle_event(event)
      linked_vulnerabilities_count = 0

      # The link cap is per vulnerability, so a single merge request has no upper bound.
      ::Vulnerabilities::MergeRequestLink
        .by_merge_request(event.data[:merge_request_id])
        .each_batch(of: BATCH_SIZE) do |links|
          vulnerability_ids = links.select(:vulnerability_id).map(&:vulnerability_id)
          linked_vulnerabilities_count += vulnerability_ids.size

          ::Vulnerabilities::BulkEsOperationService.new(
            ::Vulnerabilities::Read.by_vulnerabilities(vulnerability_ids)
          ).execute
        end

      log_extra_metadata_on_done(:linked_vulnerabilities_count, linked_vulnerabilities_count)
    end
  end
end
