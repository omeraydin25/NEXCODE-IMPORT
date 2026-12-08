# frozen_string_literal: true

module Ai
  module Catalog
    class FoundationalFlow
      module RecommendReviewers
        # The cost of asking an approver for one more review, so the flow can rank candidates by one number.
        # The weights are the starting design from https://gitlab.com/groups/gitlab-org/-/work_items/24364.
        module CandidateCost
          RECENT_REVIEW_WEIGHT = 0.25
          # Kept in every candidate's cost, so a set of several reviewers costs more than one who covers it all.
          REVIEWER_COST = 3
          BUSY_COST = 10
          OUTSIDE_WORKING_HOURS_COST = 1
          WORKING_HOURS = (8...18)

          def self.for(pending_reviews:, recent_reviews:, busy:, local_time:)
            effective_load = pending_reviews + (RECENT_REVIEW_WEIGHT * recent_reviews)
            # 2 x effective_load + 1 is the marginal cost of one more review on a load squared.
            cost = (2 * effective_load) + 1 + REVIEWER_COST
            cost += BUSY_COST if busy
            cost += OUTSIDE_WORKING_HOURS_COST if local_time.present? && WORKING_HOURS.exclude?(local_time.to_i)

            cost.round(2)
          end
        end
      end
    end
  end
end
