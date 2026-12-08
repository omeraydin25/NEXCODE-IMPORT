# frozen_string_literal: true

module Security
  module SecretDetection
    module ValidityChecks
      # Asks vendors whether partner tokens are active, within per-request bounds on
      # vendor calls and vendor time. Use one instance per request: the bounds span
      # every token type in it. GitLab never retries a vendor call.
      class PartnerTokenVerifier
        REQUEST_TIMEOUT = 5.seconds
        MAX_VENDOR_CALLS = 5
        VENDOR_TIME_BUDGET = 10.seconds

        # Both throttle by source IP, so one caller could spend GitLab's shared allowance:
        # https://gitlab.com/gitlab-org/gitlab/-/work_items/627502
        EXCLUDED_VENDORS = %i[partner_github_api partner_gcp_api].freeze

        EXCLUDED = { error: 'excluded_token_type' }.freeze
        CAP_REACHED = { error: 'partner_call_cap_reached' }.freeze
        VERIFICATION_FAILED = { error: 'verification_failed' }.freeze
        UNKNOWN = { status: 'unknown' }.freeze

        # @param token_type [String] the secret detection rule id
        # @return [Boolean] whether an enabled partner verifies the token type
        def self.supported_token_type?(token_type)
          PartnerTokens::Registry.partner_for(token_type).present?
        end

        # @param rate_limit [VendorRateLimit] the vendor call limits of the caller
        def initialize(rate_limit:)
          @rate_limit = rate_limit
          @vendor_calls = 0
          @vendor_time = 0.0
          @retry_after_by_vendor = {}
        end

        # @param token_type [String] a type for which {.supported_token_type?} is true
        # @param raw_tokens [Array<String>] distinct raw values, verified in order
        # @return [Hash{String => Hash}] { status: } or { error: } per raw token
        def verify(token_type, raw_tokens)
          vendor = PartnerTokens::Registry.rate_limit_key_for(token_type)
          return raw_tokens.index_with { EXCLUDED } if EXCLUDED_VENDORS.include?(vendor)

          client = PartnerTokens::Registry.client_for(token_type, request_timeout: REQUEST_TIMEOUT)
          return raw_tokens.index_with { GitlabTokenVerifier::UNSUPPORTED } unless client

          raw_tokens.index_with { |raw_token| verify_token(client, vendor, raw_token) }
        end

        private

        # @note A value the client would not send costs nothing, so it doesn't spend the cap or the rate limits.
        # @param client [PartnerTokens::BaseClient] the token type's client
        # @param vendor [Symbol] the partner's rate limit key, shared by the vendor's token types
        # @param raw_token [String] the raw value
        # @return [Hash] { status: } or { error: } for the raw token
        def verify_token(client, vendor, raw_token)
          return UNKNOWN unless client.verifiable?(raw_token)
          return rate_limited(vendor) if @retry_after_by_vendor.key?(vendor)
          return CAP_REACHED if cap_reached?
          return rate_limited(vendor) if throttled?(vendor)

          call_vendor(client, vendor, raw_token)
        end

        # @return [Boolean] whether the request has used its vendor calls or vendor time
        def cap_reached?
          @vendor_calls >= MAX_VENDOR_CALLS || @vendor_time >= VENDOR_TIME_BUDGET.to_f
        end

        # @note A blocked call is remembered, so the vendor's other tokens in the request don't check again.
        # @param vendor [Symbol] the partner's rate limit key
        # @return [Boolean] whether a vendor rate limit blocks the call. When it doesn't, the call is charged.
        def throttled?(vendor)
          retry_after = @rate_limit.charge(vendor)
          @retry_after_by_vendor[vendor] = retry_after if retry_after

          retry_after.present?
        end

        # @note One verify_token is one call toward the cap, even for clients that try several hosts.
        # @param client [PartnerTokens::BaseClient] the token type's client
        # @param vendor [Symbol] the partner's rate limit key
        # @param raw_token [String] the raw value
        # @return [Hash] { status: } or { error: } for the raw token
        def call_vendor(client, vendor, raw_token)
          @vendor_calls += 1
          started_at = ::Gitlab::Metrics::System.monotonic_time

          { status: status_for(client.verify_token(raw_token)) }
        rescue PartnerTokens::BaseClient::RateLimitError
          # A 429 carries no reset time the clients read, so callers wait one window of the vendor's partner_*
          # limit, from 1 second for AWS to 1 hour for Brevo.
          @retry_after_by_vendor[vendor] = ::Gitlab::ApplicationRateLimiter.period_for(vendor).to_i
          rate_limited(vendor)
        rescue PartnerTokens::BaseClient::NetworkError
          VERIFICATION_FAILED
        rescue StandardError => e
          # One faulty client must not fail the other tokens in the request.
          ::Gitlab::ErrorTracking.track_exception(e, client_class: client.class.name)
          VERIFICATION_FAILED
        ensure
          @vendor_time += ::Gitlab::Metrics::System.monotonic_time - started_at
        end

        # @note Anything other than a clear vendor verdict reads unknown, never inactive.
        # @param token_status [PartnerTokens::BaseClient::TokenStatus] the client's answer
        # @return [String] active, inactive or unknown
        def status_for(token_status)
          status = token_status.status
          ::Security::TokenStatus::STATUSES.key?(status) ? status.to_s : UNKNOWN[:status]
        end

        # @param vendor [Symbol] the partner's rate limit key
        # @return [Hash] the rate_limited error, with the seconds to wait for the vendor
        def rate_limited(vendor)
          { error: 'rate_limited', retry_after: @retry_after_by_vendor.fetch(vendor) }
        end
      end
    end
  end
end
