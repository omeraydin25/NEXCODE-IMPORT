# frozen_string_literal: true

module Search
  module Zoekt
    # Runs whether or not zoekt_move_namespaces_on_eviction is enabled, so turning the flag off can't strand a move.
    class RetiringReplicaService
      include Gitlab::Loggable
      include Gitlab::Utils::StrongMemoize

      BATCH_SIZE = 1_000

      def self.execute
        new.execute
      end

      def execute
        Replica.retiring.ordered_by_retiring_at.preload_zoekt_enabled_namespace.limit(BATCH_SIZE).each do |replica|
          process(replica)
        end
      end

      private

      def process(replica)
        enabled_namespace = replica.zoekt_enabled_namespace
        replacements = enabled_namespace.replicas.not_retiring
        # Other replicas of the namespace predate the move and aren't replacements.
        placed = replacements.created_since(replica.retiring_at)

        # Replica state comes only from index states, so a ready replacement on an offline node can't serve search yet.
        # A ready replacement can still lack a project: failed repositories count as finished, and retried or new
        # ones don't take the index out of ready.
        if searchable_ready_count(replacements) >= enabled_namespace.number_of_replicas &&
            !replica.ready_projects_not_ready_in?(replacements.ready)
          swap(replica)
        elsif !placed.exists? && !replica.on_node_over_high_watermark?
          cancel(replica)
        end
      end

      def searchable_ready_count(replacements)
        replacements.ready.preload_indices.count { |replacement| replacement.indexed_only_on?(searchable_node_ids) }
      end

      def searchable_node_ids
        Node.for_search.searchable.pluck_primary_key.to_set
      end
      strong_memoize_attr :searchable_node_ids

      def swap(replica)
        # The foreign key nulls the indices' zoekt_replica_id, so they are deleted like an evicted replica's.
        Replica.id_in(replica.id).delete_all
        log(replica, 'Deleted retiring Zoekt replica after its replacement became ready')
      end

      def cancel(replica)
        Replica.id_in(replica.id).update_all(retiring_at: nil, updated_at: Time.current)
        log(replica, 'Cancelled Zoekt namespace move because no node of the replica is over the high watermark')
      end

      def log(replica, message)
        logger.info(build_structured_payload(
          message: message,
          namespace_id: replica.namespace_id,
          replica_id: replica.id,
          retiring_at: replica.retiring_at.iso8601
        ))
      end

      def logger
        @logger ||= ::Search::Zoekt::Logger.build
      end
    end
  end
end
