# frozen_string_literal: true

module WebHooks
  class LogExecutionService
    include ::Gitlab::ExclusiveLeaseHelpers

    LOCK_TTL = 5.seconds.freeze
    LOCK_SLEEP = 0.25.seconds.freeze
    LOCK_RETRY = 25

    attr_reader :hook, :log_data, :response_category, :force

    def initialize(hook:, log_data:, response_category:, force: false)
      @hook = hook
      @log_data = log_data.as_json
      @response_category = response_category
      @force = force
    end

    def execute
      log_execution if force || hook.log_delivery?(response_category)
      update_hook_failure_state
    end

    private

    def log_execution
      mask_response_headers

      log_data['request_headers']['X-Gitlab-Token'] = _('[REDACTED]') if hook.token?

      WebHookLog.insert_log!({ web_hook: hook, **log_data })
    end

    def mask_response_headers
      return unless hook.url_variables?
      return unless log_data.key?('response_headers')

      variables_map = hook.url_variables.invert.transform_values { |variable| "{#{variable}}" }
      regex = Regexp.union(variables_map.keys)

      log_data['response_headers'].transform_values! do |value|
        regex === value ? value.gsub(regex, variables_map) : value
      end
    end

    # Perform state writes within an `Gitlab::ExclusiveLease` lock to make it
    # safe to be called concurrently from different workers.
    def update_hook_failure_state
      return unless hook.auto_disabling_enabled?

      if healthy_success?
        hook.parent.update_last_webhook_failure(hook) if hook.parent
        return
      end

      in_lock(lock_name, ttl: LOCK_TTL, sleep_sec: LOCK_SLEEP, retries: LOCK_RETRY) do |_retried|
        hook.reset # Reload within the lock so properties are guaranteed to be current.

        case response_category
        when :ok
          hook.enable!
        when :error
          hook.backoff!
        end

        hook.parent.update_last_webhook_failure(hook) if hook.parent
      end
    rescue Gitlab::ExclusiveLeaseHelpers::FailedToObtainLockError
      # In case the lock is not obtained due to numerous concurrent requests,
      # we do not attempt to update the hook status.
      #
      # This should be fine as if the lock is not obtained, it is likely due
      # to many concurrent job executions, and eventually one of these should
      # successfully obtain the lease and update the hook status.
    rescue StandardError => e
      # To avoid WebHookLog being created twice in case an exception is raised
      # when updating the hook status and the job retried.
      Gitlab::ErrorTracking.track_exception(e, hook_id: hook.id)
    end

    def healthy_success?
      return false unless response_category == :ok

      # The worker can load the hook from a lagging replica.
      ::Gitlab::Database::LoadBalancing::SessionMap.current(hook.load_balancer).use_primary { hook.reset }
      hook.recent_failures == 0 && hook.disabled_until.nil?
    end

    def lock_name
      "web_hooks:update_hook_failure_state:#{hook.id}"
    end
  end
end
