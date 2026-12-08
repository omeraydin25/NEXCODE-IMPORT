# frozen_string_literal: true

module EE
  module Types
    module UserMergeRequestInteractionType
      extend ActiveSupport::Concern

      prepended do
        field :applicable_approval_rules,
          [::Types::ApprovalRuleType],
          null: true,
          description: 'Approval rules that apply to the user for the merge request.'

        field :duo_code_review_last_level,
          ::Types::Ai::DuoCodeReviewLevelEnum,
          null: true,
          experiment: { milestone: '19.7' },
          description: 'Level of the latest review by GitLab Duo Code Review Flow on the merge request. ' \
            'Returns `null` if no review has run, if the user is not the GitLab Duo Code Review bot, ' \
            'or if the current user cannot update the merge request.'
      end

      def duo_code_review_last_level
        return unless object.duo_code_review_last_level_visible?

        BatchLoader::GraphQL.for(object.merge_request_id).batch do |merge_request_ids, loader|
          workflows = ::Ai::DuoWorkflows::Workflow.code_reviews.latest_for_merge_requests(merge_request_ids)

          workflows.each do |workflow|
            loader.call(workflow.merge_request_id, ::Gitlab::Duo::CodeReview.level_for(workflow)&.to_s)
          end
        end
      end
    end
  end
end
