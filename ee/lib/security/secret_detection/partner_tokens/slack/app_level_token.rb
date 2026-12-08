# frozen_string_literal: true

module Security
  module SecretDetection
    module PartnerTokens
      module Slack
        # apps.connections.open is the method every app-level token can call. It hands back a Socket
        # Mode URL that is never used, and writes nothing.
        # Vendor docs: https://docs.slack.dev/reference/methods/apps.connections.open
        class AppLevelToken < Base
          private

          def api_method
            'apps.connections.open'
          end

          # Socket Mode needs connections:write, so a live token created without it is refused after
          # authentication. Ref: https://docs.slack.dev/apis/events-api/using-socket-mode
          def live_token_errors
            %w[missing_scope]
          end
        end
      end
    end
  end
end
