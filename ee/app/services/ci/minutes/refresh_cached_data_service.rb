# frozen_string_literal: true

module Ci
  module Minutes
    class RefreshCachedDataService
      BATCH_SIZE = 1_000

      def initialize(root_namespace)
        @root_namespace = root_namespace
      end

      def execute
        return unless @root_namespace

        reset_ci_minutes_cache!
        update_pending_builds!
      rescue StandardError => e
        ::Gitlab::ErrorTracking.track_and_raise_for_dev_exception(
          e,
          root_namespace_id: @root_namespace.id
        )
      end

      def reset_ci_minutes_cache!
        ::Gitlab::Ci::Minutes::CachedQuota.new(@root_namespace).expire!
      end

      # rubocop: disable CodeReuse/ActiveRecord
      def update_pending_builds!
        minutes_exceeded = @root_namespace.ci_minutes_usage.minutes_used_up?

        namespace_ids_to_update.each_slice(BATCH_SIZE) do |namespace_ids|
          ::Ci::PendingBuild.where(namespace: namespace_ids).update_all(minutes_exceeded: minutes_exceeded)
        end
      end

      private

      # @note Selects groups by their top-level group, not their own organization_id. An Organization transfer moves
      #   the top-level group first and its subgroups later, so a subgroup's organization_id can be stale.
      def namespace_ids_to_update
        root_ids = @root_namespace.organization_billing_root_namespace_ids
        return @root_namespace.self_and_descendant_ids.ids unless root_ids

        ::Group.by_root_id(root_ids).ids
      end
      # rubocop: enable CodeReuse/ActiveRecord
    end
  end
end
