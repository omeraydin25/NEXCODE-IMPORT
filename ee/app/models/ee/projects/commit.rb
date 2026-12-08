# frozen_string_literal: true

module EE
  module Projects
    module Commit
      extend ::Gitlab::Utils::Override
      include ::Ai::Model

      DUO_SESSION_TRAILER_KEY = 'Duo-Session'
      # Captures the rest of the line, as Gitaly does for the trailer value, so both
      # paths agree; `SessionUrl.parse_id` rejects values that are not a session URL.
      DUO_SESSION_TRAILER_VALUE_REGEX = /^#{Regexp.escape(DUO_SESSION_TRAILER_KEY)}: ([^\r\n]*)/
      # A real squash absorbs a handful of sessions; more trailers than this are not one.
      MAX_AGENT_SESSIONS = 10

      # @note Any `Duo-Session:` trailer counts, including one from another
      #   instance, so a mirrored agent commit is still one; `agent_session_ids`
      #   is stricter because it only returns sessions that resolve here
      override :has_agent_session?
      def has_agent_session?
        return false unless project&.project_setting&.dap_session_tracking_enabled?

        duo_session_trailer_values.any?
      end

      # @return [Array<Integer>] ids of the sessions named by the `Duo-Session:`
      #   trailers, in trailer order; a squashed commit carries one per input
      # @note Capped because the message is committer-controlled and callers
      #   load and authorize every id
      def agent_session_ids
        return [] unless project&.project_setting&.dap_session_tracking_enabled?

        duo_session_trailer_values
          .lazy
          .filter_map { |value| ::Ai::DuoWorkflows::SessionUrl.parse_id(value) }
          .uniq
          .first(MAX_AGENT_SESSIONS)
      end

      def resource_parent
        project
      end

      private

      # @return [Array<String>] the `Duo-Session:` trailer values, in order
      # @note Trailers come from Gitaly when they were loaded with the commit;
      #   commits loaded from the database (MR diff commits) only have the message.
      def duo_session_trailer_values
        if trailers.present?
          Array(extended_trailers&.dig(DUO_SESSION_TRAILER_KEY).presence || trailers[DUO_SESSION_TRAILER_KEY])
        elsif safe_message.present?
          safe_message.scan(DUO_SESSION_TRAILER_VALUE_REGEX).flatten.map(&:strip)
        else
          []
        end
      end
    end
  end
end
