# frozen_string_literal: true

module Search
  module Elastic
    # The indexed `active` field is ancestor-aware, so archiving a group or scheduling it
    # for deletion makes every descendant's document stale, not just its own.
    class GroupActiveStateWorker
      include ApplicationWorker
      include Search::Worker
      prepend ::Geo::SkipSecondary

      MAX_JOBS_PER_HOUR = 3600
      BATCH_SIZE = 100

      data_consistency :delayed
      urgency :throttled
      idempotent!
      pause_control :advanced_search

      def perform(group_id)
        return unless Gitlab::CurrentSettings.elasticsearch_indexing?

        group = Group.find_by_id(group_id)
        return if group.nil?

        cursor = { current_id: group.id, depth: [group.id] }
        iterator = Gitlab::Database::NamespaceEachBatch.new(namespace_class: Namespace, cursor: cursor)

        # Checked per batch, not once on the changed group: under limited indexing a
        # subgroup can be indexed while its parent is not, and the parent's change is
        # what makes the subgroup's document stale.
        iterator.each_batch(of: BATCH_SIZE) do |namespace_ids|
          track_groups(namespace_ids)
          track_projects(namespace_ids)
        end
      end

      private

      def track_groups(namespace_ids)
        indexed = Group.id_in(namespace_ids).select(&:use_elasticsearch?)
        ::Elastic::ProcessBookkeepingService.track!(*indexed) if indexed.any?
      end

      # @note Projects index the same ancestor-aware field, so their documents go stale too.
      def track_projects(namespace_ids)
        indexed = Project.by_project_namespace(namespace_ids).with_namespace
          .reject(&:pending_delete?)
          .select(&:use_elasticsearch?)
        ::Elastic::ProcessBookkeepingService.track!(*indexed) if indexed.any?
      end
    end
  end
end
