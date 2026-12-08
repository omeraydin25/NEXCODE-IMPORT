# frozen_string_literal: true

module Gitlab
  module SidekiqMiddleware
    module Throttling
      class PoolVerdict
        STOP = 'stop'
        NORMAL = 'normal'
        NO_SIGNAL = 'no_signal'
        GAUGE_VALUES = { STOP => 1, NORMAL => 0, NO_SIGNAL => -1 }.freeze

        # If the evaluator dies, its verdicts expire and readers see no signal, which can only
        # stop throttling, never start it.
        DEFAULT_TTL = 90.seconds

        attr_reader :status, :reason, :leaders, :leaders_last_sample, :stopped_at, :stop_confirmed_at

        class << self
          # @param signal [Gitlab::Database::HealthStatus::Signals::Base]
          # @return [PoolVerdict]
          def from_signal(signal)
            status = case signal
                     when Gitlab::Database::HealthStatus::Signals::Stop then STOP
                     when Gitlab::Database::HealthStatus::Signals::Normal then NORMAL
                     else NO_SIGNAL
                     end

            new(status, signal.reason)
          end

          # @param reason [String]
          # @param interrupted [PoolVerdict, nil] the verdict before this gap, whose stop it carries
          # @return [PoolVerdict]
          def no_signal(reason, interrupted: nil)
            new(NO_SIGNAL, reason,
              stopped_at: interrupted&.stopped_at, stop_confirmed_at: interrupted&.stop_confirmed_at)
          end

          # @param connection_name [Symbol, String] load balancer name, for example :main
          # @param pool [String] PgBouncer database name
          # @return [PoolVerdict] no signal when the key is missing, expired or unreadable
          def read(connection_name, pool)
            parse(with_redis { |redis| redis.get(key(connection_name, pool)) })
          end

          # @param connection_name [Symbol, String]
          # @param pools [Array<String>]
          # @return [Hash{String => PoolVerdict}]
          def read_many(connection_name, pools)
            return {} if pools.empty?

            raws = Gitlab::Instrumentation::RedisClusterValidator.allow_cross_slot_commands do
              with_redis do |redis|
                redis.pipelined do |pipeline|
                  pools.each { |pool| pipeline.get(key(connection_name, pool)) }
                end
              end
            end

            pools.zip(raws).to_h { |pool, raw| [pool, parse(raw)] }
          end

          # @param connection_name [Symbol, String]
          # @param pool [String]
          # @param verdict [PoolVerdict]
          # @param ttl [Integer, ActiveSupport::Duration] seconds the verdict lasts
          # @return [void]
          def write(connection_name, pool, verdict, ttl: DEFAULT_TTL)
            payload = Gitlab::Json.dump({
              status: verdict.status,
              reason: verdict.reason,
              leaders: verdict.leaders,
              leaders_last_sample: verdict.leaders_last_sample,
              stopped_at: verdict.stopped_at,
              stop_confirmed_at: verdict.stop_confirmed_at
            })

            with_redis { |redis| redis.set(key(connection_name, pool), payload, ex: ttl.to_i) }

            nil
          end

          private

          # @note Fields added after the first release default to empty, so a verdict written by
          #   an older evaluator during a deploy still reads.
          # @param raw [String, nil]
          # @return [PoolVerdict]
          def parse(raw)
            data = raw ? Gitlab::Json::SafeParser.parse(raw) : nil

            return no_signal('no verdict stored') unless data.is_a?(Hash) && GAUGE_VALUES.key?(data['status'])

            new(data['status'], data['reason'].to_s,
              leaders: string_list(data['leaders']),
              leaders_last_sample: string_list(data['leaders_last_sample']),
              stopped_at: integer_or_nil(data['stopped_at']),
              stop_confirmed_at: integer_or_nil(data['stop_confirmed_at']))
          rescue JSON::ParserError
            no_signal('stored verdict is unreadable')
          end

          # @param value [Object]
          # @return [Integer, nil]
          def integer_or_nil(value)
            value.is_a?(Integer) ? value : nil
          end

          # @param value [Object]
          # @return [Array<String>]
          def string_list(value)
            value.is_a?(Array) ? value.grep(String) : []
          end

          def key(connection_name, pool)
            "gitlab:sidekiq_throttling:pool_verdict:#{connection_name}:#{pool}"
          end

          def with_redis
            Gitlab::Redis::SharedState.with { |redis| yield redis }
          end
        end

        # @param status [String] one of STOP, NORMAL, NO_SIGNAL
        # @param reason [String]
        # @param leaders [Array<String>] workers with the most non-idle connections over the activity window
        # @param leaders_last_sample [Array<String>] the same over the last sample only
        # @param stopped_at [Integer, nil] Unix time the pool's current stop began
        # @param stop_confirmed_at [Integer, nil] Unix time a pass last confirmed this stop
        def initialize(status, reason, leaders: [], leaders_last_sample: [], stopped_at: nil, stop_confirmed_at: nil)
          @status = status
          @reason = reason
          @leaders = leaders
          @leaders_last_sample = leaders_last_sample
          @stopped_at = stopped_at
          @stop_confirmed_at = stop_confirmed_at
        end

        # @return [Boolean]
        def stop?
          status == STOP
        end

        # @note A stop interrupted by no signal still counts, so one gap does not drop a stopped
        #   pool back to the stop threshold and let it flap.
        # @return [Boolean]
        def in_stop?
          stop? || stopped_at.present?
        end

        # @note A stop is only carried through a short gap: after a long outage the pool is judged
        #   afresh against the stop SLO, so a stale stop cannot throttle.
        # @param cutoff [Integer] Unix time; a stop last confirmed before it is dropped
        # @return [PoolVerdict]
        def without_stop_confirmed_before(cutoff)
          return self unless carries_stop? && stop_confirmed_at.to_i < cutoff

          self.class.no_signal(reason)
        end

        # @return [Boolean] whether this no-signal verdict carries an interrupted stop
        def carries_stop?
          status == NO_SIGNAL && stopped_at.present?
        end

        # @return [Integer] 1 for stop, 0 for normal, -1 for no signal
        def gauge_value
          GAUGE_VALUES.fetch(status)
        end
      end
    end
  end
end
