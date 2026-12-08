# frozen_string_literal: true

module Ai
  module DuoWorkflows
    # Makes the first merge request of a session close the work item that the flow of the session resolves.
    # The link does not need a closing pattern in the description.
    # https://gitlab.com/gitlab-org/gitlab/-/work_items/642283
    class LinkClosingWorkItemService
      include ::Gitlab::Loggable

      # @param workflow [Ai::DuoWorkflows::Workflow] the session that created the merge request.
      #   The caller authorizes `current_user` for the session.
      # @param merge_request [MergeRequest] the merge request that the session created
      # @param current_user [User] the user who created the merge request
      def initialize(workflow:, merge_request:, current_user:)
        @workflow = workflow
        @merge_request = merge_request
        @current_user = current_user
      end

      # @return [ServiceResponse] an error when GitLab cannot link the work item, otherwise a success
      def execute
        flow = workflow.foundational_flow
        return ServiceResponse.success unless flow&.closing_work_item_resolver
        return ServiceResponse.success if WorkflowMergeRequest.created_other_than?(workflow, merge_request)

        work_item = flow.resolve_closing_work_item_for(workflow: workflow)
        return ServiceResponse.success unless work_item

        result = ::MergeRequests::WorkItemRelations::CreateService.new(
          merge_request: merge_request,
          current_user: current_user,
          target_work_items: [work_item],
          link_type: :closes
        ).execute
        log_link_error(work_item, result) if result.error?

        result
      end

      private

      attr_reader :workflow, :merge_request, :current_user

      def log_link_error(work_item, result)
        ::Gitlab::AppLogger.warn(
          build_structured_payload_labkit(
            message: 'Duo workflow merge request does not close its work item',
            ::Labkit::Fields::ERROR_MESSAGE => [result.message, *result.payload[:errors]].compact.join(' '),
            ::Labkit::Fields::DUO_WORKFLOW_ID => workflow.id,
            merge_request_id: merge_request.id,
            work_item_id: work_item.id
          )
        )
      end
    end
  end
end
