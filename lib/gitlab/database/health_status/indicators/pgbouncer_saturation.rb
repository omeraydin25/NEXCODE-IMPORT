# frozen_string_literal: true

module Gitlab
  module Database
    module HealthStatus
      module Indicators
        # Evaluated only by PgbouncerSaturationSampler, which passes the pool and the previous
        # verdict; HealthStatus.evaluate cannot, so this does not belong in DEFAULT_INDICATORS.
        class PgbouncerSaturation < PrometheusAlertIndicator
          SLI_QUERY_KEY = :pgbouncer_saturation_sli_query
          STOP_SLO_KEY = :pgbouncer_saturation_slo
          RECOVERY_SLO_KEY = :pgbouncer_saturation_recovery_slo
          POOL_NAME_FORMAT = /\A[a-z0-9_]+\z/

          # Verdicts expire after three evaluator passes, so a slow metrics backend must fail
          # fast instead of waiting out the default HTTP timeouts.
          OPEN_TIMEOUT_SECONDS = 2
          READ_TIMEOUT_SECONDS = 5

          class << self
            # @param connection_name [Symbol] load balancer name, for example :main
            # @return [Array<String>] the PgBouncer databases that have a saturation query
            def configured_pools(connection_name)
              queries = Gitlab::CurrentSettings.prometheus_alert_db_indicators_settings
                &.with_indifferent_access
                &.dig(SLI_QUERY_KEY, connection_name)

              return [] unless queries.is_a?(Hash)

              queries.keys.grep(POOL_NAME_FORMAT)
            end

            # @note A process that cannot build the metrics client would hold the evaluator lease
            #   and produce no verdict, so it must not take the lease at all.
            # @return [Boolean]
            def client_configured?
              settings = Gitlab::CurrentSettings.prometheus_alert_db_indicators_settings&.with_indifferent_access
              return false unless settings

              # rubocop:disable Gitlab/FeatureFlagWithoutActor -- must match PrometheusAlertIndicator#client
              return settings[:prometheus_api_url].present? unless Feature.enabled?(
                :db_health_check_using_mimir_client, type: :ops)
              # rubocop:enable Gitlab/FeatureFlagWithoutActor

              settings[:mimir_api_url].present? &&
                ENV['GITLAB_MIMIR_AUTH_USER'].present? && ENV['GITLAB_MIMIR_AUTH_PASSWORD'].present?
            end
          end

          # @param context [Gitlab::Database::HealthStatus::Context]
          # @param pool [String] PgBouncer database name, for example gitlabhq_production_sidekiq_urgent
          # @param stopped [Boolean] whether the previous verdict for this pool was stop
          def initialize(context, pool:, stopped:)
            super(context)

            @pool = pool
            @stopped = stopped
          end

          private

          attr_reader :pool, :stopped

          # @return [Boolean]
          def enabled?
            Feature.enabled?(:sidekiq_throttling_pgbouncer_evaluator, :instance)
          end

          # @return [Symbol]
          def alert_condition
            ALERT_CONDITIONS[:below]
          end

          # @return [Symbol]
          def sli_query_key
            SLI_QUERY_KEY
          end

          # @note Unlike the base class, a database without its own query does not fall back to
          #   main, which would blame main's pool load on this database's workers.
          # @return [String, nil]
          def sli_query
            pool_setting(sli_query_key)
          end

          # @note A stopped pool must fall below the lower recovery SLO before it reads normal
          #   again, so a pool near the stop SLO cannot flap. Without a valid recovery SLO the
          #   stop SLO applies, so a missing setting never turns stop into no signal.
          # @return [Numeric, nil]
          def slo
            stop_slo = pool_setting(STOP_SLO_KEY)
            recovery_slo = pool_setting(RECOVERY_SLO_KEY)
            return stop_slo unless stopped && stop_slo && recovery_slo

            [stop_slo, recovery_slo].min
          end

          # @param key [Symbol]
          # @return [String, Numeric, nil]
          def pool_setting(key)
            prometheus_alert_db_indicators_settings.dig(key, connection.load_balancer.name, pool)
          end

          # @note The query can return one series per PgBouncer node. The base class reads only
          #   the first, which lets a healthy node hide a full one, and reads NaN as 0.
          # @param query [String]
          # @return [Float, nil] the highest value across all series, ignoring NaN
          def fetch_sli(query)
            Array.wrap(client.query(query)).filter_map do |metric|
              parse_sample(Array.wrap(metric.is_a?(Hash) ? metric['value'] : nil).second)
            end.max
          end

          # @note Prometheus encodes infinity as "+Inf", which Float() does not parse; a pool that
          #   reports it is saturated, so it must not be dropped.
          # @param value [Object]
          # @return [Float, nil]
          def parse_sample(value)
            return Float::INFINITY if value == '+Inf'

            Float(value, exception: false)
          end

          # @return [Hash]
          def client_options
            super.merge(open_timeout: OPEN_TIMEOUT_SECONDS, read_timeout: READ_TIMEOUT_SECONDS)
          end
        end
      end
    end
  end
end
