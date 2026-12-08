# frozen_string_literal: true

module Onboarding
  class CreateIterableTriggerWorker
    include ApplicationWorker

    CreateIterableTriggerError = Class.new(StandardError)

    MAX_RETRIES = 10
    CONCURRENCY_LIMIT = 10

    deduplicate :until_executed
    data_consistency :delayed

    idempotent!

    feature_category :onboarding

    concurrency_limit -> { CONCURRENCY_LIMIT }

    sidekiq_retry_in do |count, _exception|
      :kill if count >= MAX_RETRIES
    end

    sidekiq_retries_exhausted do |job, _exception|
      iterable_params = job['args'].first

      Gitlab::AppLogger.error(
        class: name,
        message: 'Iterable trigger dropped after retries were exhausted',
        jid: job['jid'],
        Labkit::Fields::GL_USER_ID => iterable_params['uid'],
        Labkit::Fields::GL_NAMESPACE_ID => iterable_params['namespace_id']
      )
    end

    def perform(iterable_params)
      result = ::Onboarding::CreateIterableTriggerService.new.execute(iterable_params)
      return if result.success?

      logger.error(
        structured_payload(
          Labkit::Fields::GL_USER_ID => iterable_params['uid'],
          Labkit::Fields::GL_NAMESPACE_ID => iterable_params['namespace_id'],
          message: result.errors,
          cdot_status: result.payload[:cdot_status],
          cdot_unavailable: result.payload[:cdot_unavailable]
        )
      )

      return if terminal_failure?(result)

      raise CreateIterableTriggerError
    end

    private

    def terminal_failure?(result)
      ::Gitlab::SubscriptionPortal::CdotResponseError.rejected_status?(result.payload[:cdot_status])
    end
  end
end
