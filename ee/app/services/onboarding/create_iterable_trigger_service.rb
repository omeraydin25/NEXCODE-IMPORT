# frozen_string_literal: true

module Onboarding
  class CreateIterableTriggerService
    def execute(params)
      IterableParams.report_violations(params)

      response = client.generate_iterable(params)

      if response[:success]
        ServiceResponse.success
      else
        error_message = response.dig(:data, :errors) || 'Submission failed'
        ServiceResponse.error(
          message: error_message,
          reason: :submission_failed,
          payload: { cdot_status: response[:status], cdot_unavailable: response[:unavailable].present? }
        )
      end
    end

    private

    def client
      Gitlab::SubscriptionPortal::Client
    end
  end
end
