# frozen_string_literal: true

module MergeRequests
  class RemoveUserApprovalRulesWorker
    include Gitlab::EventStore::Subscriber

    data_consistency :sticky
    feature_category :code_review_workflow
    idempotent!

    def handle_event(event)
      user_ids = event.data[:user_ids]
      return if user_ids.blank?

      project_ids = event.data[:project_ids].presence || [event.data[:project_id]].compact
      return if project_ids.blank?

      ApprovalRules::UserRulesDestroyService.new(project_ids: project_ids).execute(user_ids)
    end
  end
end
