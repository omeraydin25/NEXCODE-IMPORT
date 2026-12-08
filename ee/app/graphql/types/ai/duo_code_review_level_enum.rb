# frozen_string_literal: true

module Types
  module Ai
    class DuoCodeReviewLevelEnum < BaseEnum
      graphql_name 'DuoCodeReviewLevel'
      description 'Level of a review by GitLab Duo Code Review Flow.'

      value 'LITE', value: ::Gitlab::Duo::CodeReview::LITE_LEVEL,
        description: 'Lite review.'
      value 'STANDARD', value: ::Gitlab::Duo::CodeReview::STANDARD_LEVEL,
        description: 'Standard review.'
    end
  end
end
