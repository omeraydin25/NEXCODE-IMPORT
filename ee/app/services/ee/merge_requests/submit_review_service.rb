# frozen_string_literal: true

module EE
  module MergeRequests
    module SubmitReviewService
      extend ::Gitlab::Utils::Override

      private

      # @note Best effort: a re-review with nothing to clear, or the feature being unavailable, must not fail it.
      override :clear_requested_changes
      def clear_requested_changes(merge_request)
        result = ::MergeRequests::DestroyRequestedChangesService
          .new(project: project, current_user: current_user)
          .execute(merge_request)

        return if result[:status] == :success

        ::Gitlab::AppLogger.warn(
          message: "Submit review as reviewed: requested changes not cleared (#{result[:message]})",
          merge_request_id: merge_request.id
        )
      end
    end
  end
end
