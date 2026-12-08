# frozen_string_literal: true

module Search
  module Elastic
    # Re-indexing shared by the workers that handle organization transfers, so the
    # group-transfer and user-transfer paths cannot drift apart.
    #
    # Repository content is re-indexed with `force`. gitlab-elasticsearch-indexer only re-reads
    # files that changed since the last indexed commit, and a transfer changes none, so without
    # it blobs, commits and wiki blobs would keep the organization they were written with.
    module OrganizationTransferReindexing
      # The project associations that carry organization fields, as strings because Sidekiq
      # arguments must be JSON-native. Repository content is handled by #reindex_repository.
      PROJECT_ASSOCIATIONS =
        ::Elastic::ProcessInitialBookkeepingService::INDEXED_PROJECT_ASSOCIATIONS.map(&:to_s).freeze

      private

      def reindex_project(project)
        # Project documents are indexed regardless of limited indexing, so they are always
        # tracked. ElasticAssociationIndexerWorker narrows the association list itself when
        # the project is not indexed.
        ::Elastic::ProcessBookkeepingService.track!(project)
        ElasticAssociationIndexerWorker.perform_async(project.class.name, project.id, PROJECT_ASSOCIATIONS)

        reindex_repository(project)
      end

      # Repository content follows limited indexing, unlike the project document itself.
      def reindex_repository(project)
        return unless project.use_elasticsearch?

        ::Search::Elastic::CommitIndexerWorker.perform_async(project.id, { 'force' => true })
        reindex_wiki(project)
      end

      # A transfer can cover many containers, so spread the wiki jobs the way
      # `Groups::TransferService` does rather than enqueue them all at once.
      def reindex_wiki(container)
        ElasticWikiIndexerWorker.perform_in(
          next_wiki_interval, container.id, container.class.name, { 'force' => true }
        )
      end

      # Offsets run on across every wiki job this run schedules. A per-batch offset would
      # restart at zero for each batch and pile the jobs into the first few seconds, which is
      # not spreading.
      def next_wiki_interval
        wiki_job_offsets.next
      end

      def wiki_job_offsets
        @wiki_job_offsets ||= (0...ElasticWikiIndexerWorker::MAX_JOBS_PER_HOUR).cycle
      end
    end
  end
end
