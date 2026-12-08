# frozen_string_literal: true

module EE
  module Mutations
    module MergeRequests
      module ReviewerRereview
        extend ActiveSupport::Concern

        prepended do
          argument :duo_code_review_level, ::Types::Ai::DuoCodeReviewLevelEnum,
            required: false,
            experiment: { milestone: '19.7' },
            description: 'Level of the GitLab Duo Code Review Flow review to run when the user is the ' \
              'GitLab Duo Code Review bot. Ignored for other users, and where Standard reviews are not available ' \
              'for the project.'
        end
      end
    end
  end
end
