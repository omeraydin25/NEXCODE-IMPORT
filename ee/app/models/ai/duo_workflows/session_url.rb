# frozen_string_literal: true

module Ai
  module DuoWorkflows
    # Reads the session id back out of the URL `Workflow#web_url` builds, the
    # value the agent sandbox writes into the `Duo-Session:` commit trailer.
    class SessionUrl
      # A route path is at most 255 characters, so a legitimate URL is far shorter
      # than this; the cap only bounds what the regex has to scan.
      MAX_LENGTH = 2.kilobytes

      # @param value [Object] a `Duo-Session:` trailer value; anything but a String yields nil
      # @return [Integer, nil] id of the project-level session `value` links to on this instance
      # @note Only project sessions run in CI and write the trailer, so group session URLs are not recognised
      def self.parse_id(value)
        return unless value.is_a?(String) && value.length <= MAX_LENGTH

        value[regex, :id]&.to_i
      end

      def self.regex
        @regex ||= %r{
          \A#{Regexp.escape(Gitlab.config.gitlab.url)}
          /#{Gitlab::PathRegex.full_namespace_route_regex}/#{Gitlab::PathRegex.project_route_regex}
          /-/automate/agent-sessions/(?<id>\d{1,19})/?(?:[?\#]\S*)?\z
        }x
      end
      private_class_method :regex
    end
  end
end
