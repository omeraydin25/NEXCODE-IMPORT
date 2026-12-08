# frozen_string_literal: true

module Ai
  module ExternalAgents
    module Sessions
      # Reopens an ended session that receives events from after its end, as when a user resumes
      # an agent session that glab already completed, and records ai_agent_session_resumed.
      class ReopenService
        # Event times come from the client's clock, and glab's fallback sync can post the last
        # turn's events just after it completes the session.
        REOPEN_GRACE_PERIOD = 5.minutes

        # @param session [Ai::Governance::Session]
        # @param event_times [Array<Time>] when the ingested events occurred
        def initialize(session:, event_times:)
          @session = session
          @event_times = event_times
        end

        def execute
          # claude_code_glab is the source of every glab session, whichever agent runs it.
          return unless session.claude_code_glab? && session.reopenable?
          return unless Feature.enabled?(:ai_agent_session_reopen, session.project)

          ended_at = session.session_finished_at
          return unless ended_at

          resumed_at = resume_time_after(ended_at)
          return unless resumed_at && session.reopen_ended_at!(ended_at)

          log_reopen(ended_at, resumed_at)
          ::Ai::ExternalAgents::Sessions::AuditEventService
            .new(session: session, kind: :resumed, occurred_at: resumed_at)
            .execute
        end

        private

        attr_reader :session, :event_times

        # @note Logged whatever the AI audit event settings, so the rollout can count reopens and find
        #   sessions that are not completed again.
        def log_reopen(ended_at, resumed_at)
          ::Gitlab::AppLogger.info(
            message: 'Reopened an ended external agent session',
            session_id: session.id,
            ::Labkit::Fields::GL_PROJECT_ID => session.project_id,
            seconds_after_end: (resumed_at - ended_at).to_i
          )
        end

        # @note Whole seconds, as the endpoint stores event times. Capped at now for client clocks
        #   ahead of GitLab's, and still past the grace period, so the resume sorts after the end.
        # @return [Time, nil]
        def resume_time_after(ended_at)
          threshold = ended_at + REOPEN_GRACE_PERIOD
          earliest = event_times.map(&:floor).select { |time| time > threshold }.min
          return unless earliest

          resumed_at = [earliest, Time.current.floor].min
          resumed_at if resumed_at > threshold
        end
      end
    end
  end
end
