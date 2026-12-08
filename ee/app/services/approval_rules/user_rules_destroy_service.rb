# frozen_string_literal: true

module ApprovalRules
  class UserRulesDestroyService
    def initialize(project_ids:)
      @project_ids = project_ids
    end

    def execute(user_ids)
      delete_in_batches(ApprovalProjectRulesUser.for_project(project_ids).for_users(user_ids))
      delete_in_batches(
        ApprovalMergeRequestRulesUser.for_users(user_ids).for_approval_merge_request_rules(merge_request_rules)
      )
    end

    private

    attr_reader :project_ids

    def merge_request_rules
      ApprovalMergeRequestRule.for_unmerged_merge_requests.for_merge_request_project(project_ids)
    end

    def delete_in_batches(relation)
      relation.each_batch do |batch|
        batch.delete_all
      end
    end
  end
end
