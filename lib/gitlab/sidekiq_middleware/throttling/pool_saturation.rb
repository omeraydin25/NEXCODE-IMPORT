# frozen_string_literal: true

module Gitlab
  module SidekiqMiddleware
    module Throttling
      class PoolSaturation
        Match = Struct.new(:connection_name, :pool, :verdict, keyword_init: true)

        class << self
          # @note A stored stop outlives the evaluator feature flag by up to one verdict TTL, so
          #   turning the evaluator off must also stop readers acting on it.
          # @param worker_name [String]
          # @return [Array<Match>] the stopped pools whose evaluator named this worker a leader
          def leading_stopped_pools(worker_name)
            return [] unless Feature.enabled?(:sidekiq_throttling_pgbouncer_evaluator, :instance)

            Gitlab::Database::LoadBalancing.base_models.flat_map do |model|
              connection_name = model.connection.load_balancer.name
              pools = Gitlab::Database::HealthStatus::Indicators::PgbouncerSaturation.configured_pools(connection_name)

              PoolVerdict.read_many(connection_name, pools).filter_map do |pool, verdict|
                next unless verdict.stop? && verdict.leaders.include?(worker_name)

                Match.new(connection_name: connection_name, pool: pool, verdict: verdict)
              end
            end
          end
        end
      end
    end
  end
end
