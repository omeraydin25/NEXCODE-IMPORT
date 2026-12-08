# frozen_string_literal: true

module Security
  module SecretDetection
    module PartnerTokens
      module Slack
        # Slack answers HTTP 200 to every call and puts the verdict in the body, so the app token
        # verifiers are hand-written. Subclasses name the method their token type can call.
        class Base < BaseClient
          API_BASE_URL = 'https://slack.com/api'

          # The errors Slack documents for a token it no longer accepts.
          # Ref: https://docs.slack.dev/reference/methods/apps.connections.open#errors
          DEAD_TOKEN_ERRORS = %w[invalid_auth account_inactive token_revoked token_expired].freeze

          private

          # Both subclasses demodulize to their token type, so the vendor label is pinned here.
          def partner_name
            'slack'
          end

          def verify_partner_token(token_value)
            response = make_request(
              "#{API_BASE_URL}/#{api_method}",
              method: :post,
              body: request_body,
              headers: {
                'Authorization' => "Bearer #{token_value}",
                # Slack warns missing_charset without the charset.
                'Content-Type' => 'application/json; charset=utf-8',
                'Accept' => 'application/json'
              }
            )
            analyze_slack_response(response)
          end

          def api_method
            raise NotImplementedError, 'Subclasses must implement api_method'
          end

          def request_body
            '{}'
          end

          def dead_token_errors
            DEAD_TOKEN_ERRORS
          end

          # Errors a live token gets when it is accepted but cannot complete this call.
          def live_token_errors
            raise NotImplementedError, 'Subclasses must implement live_token_errors'
          end

          def analyze_slack_response(response)
            case response.code.to_i
            when 200
              analyze_body(response)
            when 429
              raise RateLimitError, "slack rate limited: #{response.code}"
            when 500, 502, 503, 504
              raise NetworkError, "slack service error: #{response.code}"
            else
              # unknown-never-inactive: unmapped codes are never treated as dead tokens.
              token_response(:unknown)
            end
          end

          def analyze_body(response)
            body = parse_json_response(response)
            # Shape guard: verify_token rescues parse errors but not a TypeError from indexing an array.
            return token_response(:unknown) unless body.is_a?(Hash)
            return token_response(:active) if body['ok'] == true

            case body['error']
            when *dead_token_errors
              token_response(:inactive)
            when *live_token_errors
              token_response(:active)
            else
              token_response(:unknown)
            end
          end
        end
      end
    end
  end
end
