# frozen_string_literal: true

module Security
  module ScanResultPolicies
    # Serialises one evaluation step of a merge request across the workers that run it, so that an
    # evaluation which read older state cannot write its result after a fresher one.
    module MergeRequestEvaluationLease
      TTL = 5.minutes
      # A busy lease means another job is running the step. Callers re-enqueue rather than raise,
      # so contention adds one delayed job and no Sidekiq retries.
      BUSY_RETRY_DELAY = 10.seconds

      # @return [Boolean] true after yielding under the lease, false without yielding when another job holds it
      def self.with_lease(step, merge_request_id)
        key = "security_policy_mr_evaluation:#{step}:#{merge_request_id}"
        uuid = Gitlab::ExclusiveLease.new(key, timeout: TTL).try_obtain
        return false unless uuid

        begin
          yield
        ensure
          Gitlab::ExclusiveLease.cancel(key, uuid)
        end

        true
      end
    end
  end
end
