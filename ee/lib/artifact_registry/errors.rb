# frozen_string_literal: true

module ArtifactRegistry
  module Errors
    class Error < StandardError
      attr_reader :status, :request_id

      def initialize(message = nil, status: nil, request_id: nil)
        super(message)
        @status = status
        @request_id = request_id
      end
    end

    AuthorizationError = Class.new(Error)

    class UnavailableError < Error
      attr_reader :retry_after

      # @param retry_after [Integer, nil] seconds from AR's Retry-After header, set on a 429 or 5xx only
      def initialize(message = nil, status: nil, request_id: nil, retry_after: nil)
        super(message, status: status, request_id: request_id)
        @retry_after = retry_after
      end
    end

    ConfigurationError = Class.new(Error)

    class ApiError < Error
      attr_reader :code, :details

      def initialize(message = nil, status: nil, code: nil, request_id: nil, details: nil)
        super(message, status: status, request_id: request_id)
        @code = code
        @details = details
      end
    end

    # A 403 that names a namespace state the platform set, not a credential failure, so it is never reported.
    class NamespaceStateError < ApiError
      CODES = %w[namespace_suspended namespace_limit_blocked namespace_disabled namespace_blocked].freeze
    end

    # A 422 on an RPM repository create or update: the key is missing, of another namespace or format,
    # or equal to the secondary key.
    class InvalidSigningKeyError < ApiError
      CODE = 'invalid_signing_key'
    end
  end
end
