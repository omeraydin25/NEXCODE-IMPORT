# frozen_string_literal: true

module Notes
  class ResolveService < ::BaseService
    prepend RateLimitedService

    rate_limit key: :discussions_resolve, opts: { scope: { user: :current_user } }

    def execute(note)
      return resolve_thread(note) if Feature.enabled?(:resolve_note_resolves_thread, note.resource_parent)

      # Already resolved: no-op to avoid re-posting the "resolved all threads" note.
      return if note.resolved?

      note.resolve!(current_user)

      case note.noteable
      when MergeRequest
        ::MergeRequests::ResolvedDiscussionNotificationService
          .new(project: project, current_user: current_user)
          .execute(note.noteable)
      end
    end

    private

    # @note Needs the thread's permission: a reply's author can resolve their own note but not always the thread.
    def resolve_thread(note)
      discussion = note.discussion
      raise Gitlab::Access::AccessDeniedError unless discussion.can_resolve?(current_user)

      # This call already counted against the rate limit.
      ::Discussions::ResolveService
        .new(project, current_user, one_or_more_discussions: discussion)
        .execute_without_rate_limiting

      note.reset
    end
  end
end
