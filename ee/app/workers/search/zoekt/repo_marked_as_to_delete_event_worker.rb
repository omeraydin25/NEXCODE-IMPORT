# frozen_string_literal: true

module Search
  module Zoekt
    class RepoMarkedAsToDeleteEventWorker
      include Gitlab::EventStore::Subscriber
      include Search::Zoekt::EventWorker
      prepend ::Geo::SkipSecondary

      PENDING_TASKS_LIMIT = 5_000
      PENDING_TASKS_PER_NODE_LIMIT = 1_000

      idempotent!

      defer_on_database_health_signal :gitlab_main, [:zoekt_repositories, :zoekt_tasks], 10.minutes

      BATCH_SIZE = 500

      def handle_event(_event)
        scope = repositories_to_delete
        return false if scope.nil?

        created_count = scope.limit(BATCH_SIZE).create_bulk_tasks(task_type: :delete_repo)

        reemit_event if created_count > 0
      end

      private

      def repositories_to_delete
        if Feature.enabled?(:zoekt_prioritize_delete_tasks, :instance)
          # Delete order doesn't matter, and an ORDER BY here can make PostgreSQL walk the
          # primary key past millions of rows instead of using the state index.
          batch = Repository.should_be_deleted
            .not_on_nodes(Task.node_ids_with_open_delete_tasks(count: PENDING_TASKS_PER_NODE_LIMIT))
            .without_pending_tasks_of_type(:delete_repo)
            .limit(BATCH_SIZE)

          return Repository.id_in(batch.select(:id))
        end

        Repository.should_be_deleted if preflight_check?
      end

      def preflight_check?
        Search::Zoekt::Task.join_nodes
                            .pending_or_processing
                            .delete_repo
                            .limit(PENDING_TASKS_LIMIT)
                            .count < PENDING_TASKS_LIMIT
      end

      def reemit_event
        return unless Repository.should_be_deleted.exists?

        Gitlab::EventStore.publish(RepoMarkedAsToDeleteEvent.new(data: {}))
      end
    end
  end
end
