# frozen_string_literal: true

module Security
  module SecretDetection
    module PartnerTokens
      module Slack
        # apps.manifest.validate checks a manifest against the schema and changes nothing, so it is
        # the one app-manifest method a configuration token can call without side effects.
        # Vendor docs: https://docs.slack.dev/reference/methods/apps.manifest.validate
        class AppConfigurationToken < Base
          # Slack takes the manifest as a JSON string inside the JSON body.
          MANIFEST = { display_information: { name: 'GitLab validity check' } }.to_json.freeze
          REQUEST_BODY = { manifest: MANIFEST }.to_json.freeze

          private

          def api_method
            'apps.manifest.validate'
          end

          def request_body
            REQUEST_BODY
          end

          # This method also returns invalid_auth for a disallowed IP, so it cannot prove the token dead.
          # Ref: https://docs.slack.dev/reference/methods/apps.manifest.validate#errors
          def dead_token_errors
            DEAD_TOKEN_ERRORS - %w[invalid_auth]
          end

          # Authentication happens before validation, so a manifest Slack rejects still proves the
          # token was accepted.
          def live_token_errors
            %w[invalid_manifest]
          end
        end
      end
    end
  end
end
