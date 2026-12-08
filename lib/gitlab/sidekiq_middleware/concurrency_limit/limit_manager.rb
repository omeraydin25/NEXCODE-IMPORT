# frozen_string_literal: true

module Gitlab
  module SidekiqMiddleware
    module ConcurrencyLimit
      class LimitManager
        include Gitlab::Utils::StrongMemoize

        TTL = 30.minutes
        OVERRIDE_MAX_TTL = 1.day
        InvalidOverrideError = Class.new(StandardError)
        attr_reader :worker_name

        def initialize(worker_name:, prefix:)
          @worker_name = worker_name
          @prefix = prefix
        end

        # Pauses take precedence over overrides; overrides take precedence over adaptive limits.
        # Missing Redis values fall back to the worker default in this shard's runtime context.
        def current_limit
          resolve_current_limit { nil }
        end

        # {#current_limit}, calling the block for the values {#pipeline_limits} reads only when they can apply.
        # @yieldparam default [Integer] the worker default
        # @yieldreturn [Array<String, nil>, nil] the override and adaptive limits, or nil to read them here
        def resolve_current_limit
          return 0 if worker_klass.nil?

          limit = default_limit
          local_limit_for(limit) || stored_limit_or(limit, yield(limit) || read_limits)
        end

        # Enqueue processes use the destination shard's default without changing execution-time resolution.
        def enqueue_limit
          return 0 unless worker_klass.respond_to?(:get_concurrency_limit)

          effective_limit(
            worker_klass.get_concurrency_limit(calculated_default: -> { enqueue_default })
          )
        rescue ::Redis::BaseError => e
          Gitlab::ErrorTracking.track_exception(e, worker_class: worker_name)
          local_enqueue_default
        end

        # Adaptive calculations must never use an operator's override as their starting value.
        def adaptive_limit
          stored_adaptive_limit || default_limit
        end

        def override_active?
          with_redis { |r| !r.get(override_limit_key).nil? }
        end

        def set_override_limit!(value, ttl: TTL.to_i)
          unless worker_klass.is_a?(Class) && worker_klass.include?(ApplicationWorker)
            raise InvalidOverrideError, 'Unknown Sidekiq worker'
          end

          # The Redis key is built from worker_name, but readers build it from the class name.
          raise InvalidOverrideError, "Use the class name #{worker_klass.name}" unless worker_klass.name == worker_name

          if worker_name == 'ConcurrencyLimit::ResumeWorker'
            raise InvalidOverrideError, 'The deferred-job resumer cannot be limited'
          end

          if default_limit < 0 || worker_klass.configured_concurrency_limit.to_i < 0
            raise InvalidOverrideError, 'Worker is paused'
          end

          unless middleware_enabled?
            raise InvalidOverrideError, 'Concurrency limits are disabled by sidekiq_concurrency_limit_middleware'
          end

          if disabled_for_worker?
            raise InvalidOverrideError,
              "Concurrency limits are disabled for this worker by #{disable_flag_name}"
          end

          raise InvalidOverrideError, 'Limit must be a positive integer' unless value.is_a?(Integer) && value > 0

          unless ttl.is_a?(Integer) && ttl.between?(1, OVERRIDE_MAX_TTL.to_i)
            raise InvalidOverrideError, "TTL must be an integer between 1 and #{OVERRIDE_MAX_TTL.to_i} seconds"
          end

          with_redis { |r| r.set(override_limit_key, value, ex: ttl) }
          log_override('set', limit: value, ttl: ttl)
        end

        def clear_override_limit!
          with_redis { |r| r.del(override_limit_key) }
          log_override('reset')
        end

        def override_status
          value, ttl = with_redis do |r|
            r.pipelined do |pipeline|
              pipeline.get(override_limit_key)
              pipeline.ttl(override_limit_key)
            end
          end

          { limit: value&.to_i, ttl: ttl >= 0 ? ttl : nil }
        end

        def stored_adaptive_limit
          with_redis { |r| r.get(current_limit_key) }&.to_i
        end

        # @note Unlike {#current_limit}, never calculates a shard-derived default: outside Sidekiq the calling
        #   process cannot know the shard's size, so that default is nil with default_limit_requires_shard_context.
        # @return [Hash] the effective limit, its :source (:middleware_disabled, :worker_bypassed, :paused,
        #   :override, :adaptive or :default), and the class, adaptive and override limits and flags it came from
        def status
          override = override_status
          adaptive = stored_adaptive_limit
          class_limit = configured_class_limit
          default_requires_shard_context = class_limit.nil? && default_calculation_enabled?
          default = default_requires_shard_context ? nil : class_limit.to_i
          enabled = middleware_enabled?
          bypassed = disabled_for_worker?

          effective_limit, source = resolve_status(
            enabled: enabled, bypassed: bypassed, default: default, override: override[:limit], adaptive: adaptive
          )

          {
            effective_limit: effective_limit,
            source: source,
            class_limit: class_limit,
            adaptive_limit: adaptive,
            override_limit: override[:limit],
            override_ttl: override[:ttl],
            default_limit_requires_shard_context: default_requires_shard_context,
            middleware_enabled: enabled,
            disabled_for_worker: bypassed
          }
        end

        # @param pipeline [Redis::PipelinedConnection]
        # @return [Redis::Future] the override and adaptive limits, for {#current_limit_from}
        def pipeline_limits(pipeline)
          pipeline.mget(override_limit_key, current_limit_key)
        end

        # {#current_limit} from the values that {#pipeline_limits} read.
        # @param limits [Array<String, nil>] the override and adaptive limits, in that order
        # @return [Integer]
        def current_limit_from(limits)
          return 0 if worker_klass.nil?

          effective_limit(default_limit, limits)
        end

        # Updates the current limit value in Redis
        # @param value [Integer] The new limit value to set
        def set_current_limit!(value)
          with_redis do |r|
            # An override may be set after the adaptive controller's initial check.
            r.eval(<<~LUA, keys: [override_limit_key, current_limit_key], argv: [value.to_i, TTL.to_i])
              if redis.call('EXISTS', KEYS[1]) == 1 then
                return 0
              end
              redis.call('SET', KEYS[2], ARGV[1], 'EX', ARGV[2])
              return 1
            LUA
          end
        end

        private

        def enqueue_default
          if EnqueueLimit.enabled_for?(worker_klass)
            published = EnqueueLimit.read(worker_klass)
            return published unless published.nil?
          end

          local_enqueue_default
        end

        def local_enqueue_default
          configured = worker_klass.configured_concurrency_limit
          return configured.to_i unless configured.nil?

          # Capacity variables describe this process, not the destination of a cross-shard enqueue.
          return 0 unless Gitlab::Runtime.sidekiq? &&
            Sidekiq.default_configuration.capsules.values.any? { |capsule| capsule.queues.include?(worker_klass.queue) }

          default_limit
        end

        def effective_limit(limit, prefetched = nil)
          local_limit_for(limit) || stored_limit_or(limit, prefetched || read_limits)
        end

        def stored_limit_or(limit, limits)
          override, value = limits
          (override || value)&.to_i || limit
        end

        def read_limits
          with_redis { |r| r.mget(override_limit_key, current_limit_key) }
        end

        # Paused workers, and workers whose limits are off, ignore the stored limits.
        def local_limit_for(limit)
          return limit if limit < 0
          # get_concurrency_limit returns 0 both when the flag is off and for unlimited workers.
          return 0 if limit == 0 && !middleware_enabled?

          nil
        end

        def worker_klass
          worker_name.safe_constantize
        end
        strong_memoize_attr(:worker_klass)

        def default_limit
          worker_klass.respond_to?(:get_concurrency_limit) ? worker_klass.get_concurrency_limit : 0
        end

        # @return [Integer, nil] nil when the worker relies on the shard-derived default; 0 for non-workers,
        #   matching {#default_limit}
        def configured_class_limit
          worker_klass.respond_to?(:configured_concurrency_limit) ? worker_klass.configured_concurrency_limit : 0
        end

        # @return [Array(Integer, Symbol), Array(nil, Symbol)] the effective limit and its source, see {#status}
        def resolve_status(enabled:, bypassed:, default:, override:, adaptive:)
          return [0, :middleware_disabled] unless enabled
          return [0, :worker_bypassed] if bypassed
          return [default, :paused] if default && default < 0
          return [override, :override] if override
          return [adaptive, :adaptive] if adaptive

          [default, :default]
        end

        def middleware_enabled?
          Feature.enabled?(:sidekiq_concurrency_limit_middleware, Feature.current_request, type: :ops)
        end

        def default_calculation_enabled?
          Feature.enabled?(:sidekiq_concurrency_limit_default_calculation, Feature.current_request, type: :ops)
        end

        def disable_flag_name
          "disable_sidekiq_concurrency_limit_middleware_#{worker_name}"
        end

        def disabled_for_worker?
          Feature.enabled?(
            :"disable_sidekiq_concurrency_limit_middleware_#{worker_name}", # rubocop:disable Gitlab/FeatureFlagKeyDynamic -- need to check against worker name dynamically
            Feature.current_request,
            type: :worker,
            default_enabled_if_undefined: false
          )
        end

        def log_override(action, limit: nil, ttl: nil)
          Gitlab::SidekiqLogging::ConcurrencyLimitLogger.instance.override_log(worker_name, action, limit, ttl)
        end

        def with_redis(&block)
          Gitlab::Redis::QueuesMetadata.with(&block) # rubocop:disable CodeReuse/ActiveRecord -- Not active record
        end

        def current_limit_key
          @current_limit_key ||= "#{@prefix}:{#{@worker_name.underscore}}:current_limit"
        end

        def override_limit_key
          @override_limit_key ||= "#{@prefix}:{#{@worker_name.underscore}}:override_limit"
        end
      end
    end
  end
end
