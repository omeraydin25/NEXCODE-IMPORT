# frozen_string_literal: true

class BackfillMergeRequestStatusesInVulnerabilities < Elastic::Migration
  include ::Search::Elastic::MigrationDatabaseBackfillHelper

  batch_size 10_000
  batched!
  throttle_delay 15.seconds
  retry_on_failure

  DOCUMENT_TYPE = ::Vulnerabilities::Read

  def respect_limited_indexing?
    false
  end

  def item_to_preload
    { project: :namespace }
  end

  # @note Vulnerabilities::Read#es_parent raises on a read whose project is gone, failing the
  #   whole batch inside track!. There is no foreign key across gitlab_sec and gitlab_main_org,
  #   and loose foreign key cleanup is asynchronous.
  def referenceable_documents(documents)
    referenceable, orphaned = documents.partition { |document| document.project.present? }

    if orphaned.any?
      log 'Skipped vulnerability reads with no project',
        count: orphaned.size, project_ids: orphaned.map(&:project_id).uniq
    end

    referenceable
  end

  private

  def document_primary_key
    :vulnerability_id
  end

  # @note completed? takes its MAX from this relation too, so the logged documents_remaining
  #   only spans the next batch.
  def documents_after_current_id
    super.with_merge_request_links(after_vulnerability_id: current_id, limit: limit_per_iteration)
  end
end
