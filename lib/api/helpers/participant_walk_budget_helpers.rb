# frozen_string_literal: true

module API
  module Helpers
    module ParticipantWalkBudgetHelpers
      # @return [void]
      # @note Call it before the endpoint changes anything: a caller whose budget is spent gets
      #   `429 Too Many Requests`, and later participant computations in the request are charged to the budget.
      def check_participant_walk_budget!
        scope = current_user ? { user: current_user } : { ip: ip_address }

        check_rate_limit!(::Gitlab::RateLimit::ParticipantWalkBudget::KEY, scope: scope, peek: true)
        ::Gitlab::RateLimit::ParticipantWalkBudget.start(scope)

        nil
      end
    end
  end
end
