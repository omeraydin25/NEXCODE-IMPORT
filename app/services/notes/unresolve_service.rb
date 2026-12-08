# frozen_string_literal: true

module Notes
  class UnresolveService < ::BaseService
    prepend RateLimitedService

    rate_limit key: :discussions_resolve, opts: { scope: { user: :current_user } }

    def execute(note)
      return unresolve_thread(note) if Feature.enabled?(:resolve_note_resolves_thread, note.resource_parent)

      merge_request = note.noteable if note.noteable.is_a?(MergeRequest)
      all_discussions_resolved_before = merge_request.present? && note.resolved? &&
        merge_request.discussions_resolved?

      note.unresolve!

      return unless merge_request

      ::MergeRequests::UnresolvedDiscussionNotificationService
        .new(project: project, current_user: current_user)
        .execute(merge_request, all_discussions_resolved_before: all_discussions_resolved_before)
    end

    private

    # @note Needs the thread's permission: a reply's author can reopen their own note but not always the thread.
    def unresolve_thread(note)
      discussion = note.discussion
      raise Gitlab::Access::AccessDeniedError unless discussion.can_resolve?(current_user)

      # This call already counted against the rate limit.
      ::Discussions::UnresolveService.new(discussion, current_user).execute_without_rate_limiting

      note.reset
    end
  end
end
