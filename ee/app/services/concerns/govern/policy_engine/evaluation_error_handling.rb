# frozen_string_literal: true

module Govern
  module PolicyEngine
    module EvaluationErrorHandling
      # Raised for an engine fault, so that Sidekiq retries the job.
      EngineUnavailableError = Class.new(StandardError)

      # Raised when the policy store fails, which fails every evaluation of a job.
      PolicyStoreUnavailableError = Class.new(StandardError)

      # Temporary errors, which are retried.
      RETRIABLE_ERRORS = [
        ActiveRecord::ConnectionNotEstablished, ActiveRecord::QueryAborted,
        ActiveRecord::TransactionRollbackError, ActiveRecord::LockWaitTimeout,
        EngineUnavailableError, PolicyStoreUnavailableError
      ].freeze

      ERRORS_BY_KIND = {
        engine_runtime_error: EngineUnavailableError,
        policy_store_error: PolicyStoreUnavailableError
      }.freeze

      private

      def handle_evaluation_failures(**context)
        yield
      rescue *RETRIABLE_ERRORS
        raise
      rescue StandardError => e
        Gitlab::ErrorTracking.track_exception(e, **context)
      end

      # @note A failed read fails the job once, instead of once for each project.
      # @return [Object, false] what the block returns, or false when a retry would fail the same way
      # @raise [PolicyStoreUnavailableError] when the store failed
      def handle_policy_read_failures(**context)
        yield
      rescue *RETRIABLE_ERRORS
        raise
      rescue Gitlab::PolicyStore::Error => e
        Gitlab::ErrorTracking.track_exception(e, **context)

        raise PolicyStoreUnavailableError, e.message
      rescue StandardError => e
        Gitlab::ErrorTracking.track_exception(e, **context)

        false
      end

      # @note Other faults are already tracked and would fail the same way on a retry.
      def evaluate_with_engine!(**args)
        result = Govern::PolicyEngine::EvaluateService.new(**args).execute
        error = ERRORS_BY_KIND[result.error_kind]
        raise error, result.error if error

        result
      end
    end
  end
end
