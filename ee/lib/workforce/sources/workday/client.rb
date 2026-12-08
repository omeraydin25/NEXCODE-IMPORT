# frozen_string_literal: true

module Workforce
  module Sources
    class Workday
      # Fetches Workday custom reports (RaaS) as JSON, authenticated with the refresh token
      # of an API client for integrations. Errors never carry URLs, credentials or response bodies.
      class Client
        # Workday builds a report on request, which takes minutes for a large workforce.
        DEFAULT_TIMEOUT = 5.minutes
        TOKEN_TIMEOUT = 30.seconds
        OPEN_TIMEOUT = 5.seconds

        # Sized for 50,000 people at several hundred bytes per row.
        MAX_RESPONSE_SIZE = 32.megabytes
        PARSE_LIMITS = {
          max_depth: 8,
          max_array_size: 100_000,
          max_hash_size: 100,
          max_total_elements: 2_000_000,
          max_json_size_bytes: MAX_RESPONSE_SIZE
        }.freeze

        # Workday answers a wrong client or refresh token with 400 `invalid_grant` or 401.
        REJECTED_CREDENTIALS_STATUSES = [400, 401, 403].freeze
        DENIED_REPORT_STATUSES = [401, 403].freeze

        # @param integration [Integrations::Workday]
        # @param timeout [ActiveSupport::Duration, Integer] seconds allowed for each request
        # @param total_timeout [ActiveSupport::Duration, Integer, nil] seconds allowed for all requests together
        def initialize(integration, timeout: DEFAULT_TIMEOUT, total_timeout: nil)
          @integration = integration
          @timeout = timeout
          @deadline = total_timeout && (::Gitlab::Metrics::System.monotonic_time + total_timeout)
        end

        # @return [void]
        # @raise [Workforce::Sources::Base::Error] when the refresh token cannot be exchanged
        def authenticate
          access_token

          nil
        end

        # @param url [String] URL of a report as Workday shows it
        # @return [Array] the entries of the report, not validated
        # @raise [Workforce::Sources::Base::Error]
        def report_entries(url)
          response = perform do
            # The token comes first, so the report gets only the time the exchange left.
            headers = { 'Authorization' => "Bearer #{access_token}" }

            ::Gitlab::HTTP.get(url, request_options(timeout).merge(headers: headers, max_bytes: MAX_RESPONSE_SIZE))
          end

          raise Base::AuthenticationError if DENIED_REPORT_STATUSES.include?(response.code)
          raise Base::UnreachableError unless response.success?

          entries = parse(response.body)['Report_Entry']
          raise Base::InvalidResponseError unless entries.is_a?(Array)

          entries
        end

        private

        attr_reader :integration, :timeout, :deadline

        def access_token
          # A failed exchange is remembered, so the second report does not repeat it.
          raise @token_error if @token_error

          @access_token ||= exchange_refresh_token
        rescue Base::Error => e
          @token_error = e
          raise
        end

        def exchange_refresh_token
          response = perform do
            ::Gitlab::HTTP.post(integration.token_url, request_options([timeout, TOKEN_TIMEOUT].min).merge(
              basic_auth: { username: integration.client_id, password: integration.client_secret },
              body: { grant_type: 'refresh_token', refresh_token: integration.refresh_token }
            ))
          end

          raise Base::AuthenticationError if REJECTED_CREDENTIALS_STATUSES.include?(response.code)
          raise Base::UnreachableError unless response.success?

          token = parse(response.body)['access_token']
          raise Base::InvalidResponseError unless token.is_a?(String) && token.present?

          token
        end

        def request_options(seconds)
          seconds = seconds_left(seconds)

          # A redirect could send the credentials to another host.
          { timeout: seconds, open_timeout: [seconds, OPEN_TIMEOUT.to_i].min, follow_redirects: false }
        end

        # @note `timeout` limits the wait for the first byte and then the read of the body, each on
        #   its own, so a request can take up to twice the time that is left.
        def seconds_left(seconds)
          return seconds.to_i unless deadline

          seconds = [seconds, deadline - ::Gitlab::Metrics::System.monotonic_time].min.floor
          raise Base::UnreachableError if seconds < 1

          seconds
        end

        def perform
          yield
        rescue ::Gitlab::HTTP::ResponseSizeTooLarge
          raise Base::ResponseTooLargeError
        rescue *::Gitlab::HTTP::HTTP_ERRORS, ::Gitlab::HTTP::Error, URI::InvalidURIError, ArgumentError
          raise Base::UnreachableError
        end

        def parse(body)
          parsed = ::Gitlab::Json::SafeParser.parse(body.to_s, **PARSE_LIMITS)
          raise Base::InvalidResponseError unless parsed.is_a?(Hash)

          parsed
        rescue JSON::ParserError
          # The parser error can quote the body, so it is not kept as the cause.
          raise Base::InvalidResponseError, cause: nil
        end
      end
    end
  end
end
