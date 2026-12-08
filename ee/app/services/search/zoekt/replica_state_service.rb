# frozen_string_literal: true

module Search
  module Zoekt
    class ReplicaStateService
      def self.execute
        new.execute
      end

      def execute
        if Replica.pending.exists?
          replicas = pending_replicas_with_all_ready_indices.pluck_time_to_ready_attributes
          Replica.id_in(replicas.map(&:first)).update_all(state: :ready, updated_at: Time.current) if replicas.any?
          observe_time_to_ready(replicas)
        end

        return unless Replica.ready.exists?

        ready_replicas_with_non_ready_indices.update_all(state: :pending, updated_at: Time.current)
      end

      private

      def pending_replicas_with_all_ready_indices
        Replica.pending.with_all_ready_indices
      end

      def ready_replicas_with_non_ready_indices
        Replica.ready.with_non_ready_indices
      end

      # @param replicas [Array<Array(Integer, Time, Boolean)>] from {Replica.pluck_time_to_ready_attributes}
      # @return [void]
      def observe_time_to_ready(replicas)
        now = Time.current

        replicas.each do |_id, enabled_at, first_ready|
          ::Gitlab::Metrics::ZoektRolloutSlis.observe_time_to_ready(now - enabled_at) if first_ready
        end

        nil
      end
    end
  end
end
