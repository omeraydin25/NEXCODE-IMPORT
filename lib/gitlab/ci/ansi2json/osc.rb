# frozen_string_literal: true

require 'uri'

module Gitlab
  module Ci
    module Ansi2json
      # Interprets an OSC payload: the text between `ESC ]` and its terminator.
      # Only OSC 8 (hyperlink) is acted on; other OSC sequences are discarded.
      # Hyperlinks are scoped to a single line: an OSC 8 open without a matching
      # close does not carry over to the next line, because hyperlinks spanning
      # physical lines are not supported.
      module Osc
        # Every segment inside a link carries its own copy of the URL, so a
        # long URL with many style changes would blow up trace.json.
        MAX_URL_LENGTH = 2048

        def self.apply(payload, line)
          command, _params, url = payload.split(';', 3)
          return unless command == '8' && url

          return line.clear_hyperlink_url if url.empty?

          # A new open replaces the current link, even when the URL is rejected,
          # so an unsafe URL ends the link instead of keeping the previous one.
          safe_url?(url) ? line.set_hyperlink_url(url) : line.clear_hyperlink_url
        end

        def self.safe_url?(url)
          uri = URI.parse(url)
          return false unless %w[http https].include?(uri.scheme) && uri.host.present?

          # `&`, `<`, `>` and control characters take 6 bytes each in trace.json,
          # so count the URL as it is written out. The parse above already
          # rejects invalid UTF-8, which Gitlab::Json.dump would raise on.
          Gitlab::Json.dump(url).bytesize <= MAX_URL_LENGTH
        rescue URI::InvalidURIError
          false
        end
      end
    end
  end
end
