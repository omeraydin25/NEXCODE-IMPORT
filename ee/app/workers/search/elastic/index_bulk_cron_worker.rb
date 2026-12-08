# frozen_string_literal: true

module Search
  module Elastic
    class IndexBulkCronWorker # rubocop:disable Scalability/IdempotentWorker -- cron worker
      include ::Elastic::BulkCronWorker

      worker_resource_boundary :cpu
      urgency :low
      defer_on_database_health_signal :gitlab_main
      data_consistency :sticky, feature_flag: :search_elastic_bulk_index_replica_reads

      REPLICA_READ_INDICATORS = [::Gitlab::Database::HealthStatus::Indicators::PatroniApdex].freeze

      # Skips the primary's WAL indicators while batches read from replicas: pausing them doesn't reduce the primary's
      # WAL, it only stops indexing. Primary reads can write hint-bit WAL, so they keep the default indicators.
      def self.database_health_check_attrs
        attrs = super
        return attrs unless get_data_consistency_feature_flag_enabled?
        return attrs unless Feature.enabled?(:search_elastic_bulk_index_skip_wal_indicator, Feature.current_request)

        attrs.merge(indicators: REPLICA_READ_INDICATORS)
      end

      private

      def service
        ::Elastic::ProcessBookkeepingService.new
      end

      # Sidekiq's scheduler pushes a requeue through the client middleware again, with its own flag check, so a
      # job requeued without a max score can still get WAL locations. It must not read an uncapped batch from a replica.
      def process_shard(shard_number, max_score = nil)
        return super if max_score

        ::Gitlab::Database::LoadBalancing::SessionMap
          .with_sessions(::Gitlab::Database::LoadBalancing.base_models)
          .use_primary { super }
      end

      def with_job_args(shard_number)
        return super unless self.class.get_data_consistency_feature_flag_enabled?

        # Only the primary's WAL location covers every ref at or below max_score.
        ::Gitlab::Database::LoadBalancing::SessionMap
          .with_sessions(::Gitlab::Database::LoadBalancing.base_models)
          .use_primary { yield [shard_number, service.class.max_score(shard_number)] }
      end
    end
  end
end
