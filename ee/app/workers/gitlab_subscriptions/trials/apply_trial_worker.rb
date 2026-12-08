# frozen_string_literal: true

module GitlabSubscriptions
  module Trials
    class ApplyTrialWorker
      include ApplicationWorker
      include Gitlab::Experiment::Dsl

      ApplyTrialError = Class.new(StandardError)

      MAX_RETRIES = 10
      CONCURRENCY_LIMIT = 10

      deduplicate :until_executed
      data_consistency :always
      idempotent!
      urgency :high
      feature_category :plan_provisioning

      concurrency_limit -> { CONCURRENCY_LIMIT }

      sidekiq_retry_in do |count, _exception|
        :kill if count >= MAX_RETRIES
      end

      sidekiq_retries_exhausted do |job, _exception|
        uid, trial_user_information = job['args']

        Gitlab::AppLogger.error(
          class: name,
          message: 'Trial not applied after retries were exhausted',
          jid: job['jid'],
          Labkit::Fields::GL_USER_ID => uid,
          Labkit::Fields::GL_NAMESPACE_ID => trial_user_information['namespace_id']
        )
      end

      def perform(current_user_id, trial_user_information)
        service = GitlabSubscriptions::Trials::ApplyTrialService
                    .new(uid: current_user_id, trial_user_information: trial_user_information.deep_symbolize_keys)
        result = service.execute

        if result.success?
          enroll_in_trial_first_steps_checklist(current_user_id, trial_user_information)
          return
        end

        logger.error(
          structured_payload(
            Labkit::Fields::GL_USER_ID => current_user_id,
            Labkit::Fields::GL_NAMESPACE_ID => trial_user_information['namespace_id'],
            message: result.errors,
            cdot_status: result.payload[:cdot_status],
            cdot_unavailable: result.payload[:cdot_unavailable]
          )
        )

        return unless service.valid_to_generate_trial?
        return if terminal_failure?(result)

        raise ApplyTrialError
      end

      private

      def enroll_in_trial_first_steps_checklist(current_user_id, trial_user_information)
        namespace_id = trial_user_information.deep_symbolize_keys[:namespace_id]
        group = Group.find_by_id(namespace_id)
        return unless group&.root?

        # run tracks the assignment event through the publishing behaviour.
        experiment(:trial_first_steps_checklist, namespace: group).run
      rescue StandardError => e
        # Never re-raise: a raise would retry the whole trial apply.
        Gitlab::ErrorTracking.track_exception(
          e, user_id: current_user_id, namespace_id: namespace_id, experiment: :trial_first_steps_checklist
        )
      end

      def terminal_failure?(result)
        ::Gitlab::SubscriptionPortal::CdotResponseError.rejected_status?(result.payload[:cdot_status])
      end
    end
  end
end
