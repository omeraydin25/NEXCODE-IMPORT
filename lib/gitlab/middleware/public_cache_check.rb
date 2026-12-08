# frozen_string_literal: true

module Gitlab
  module Middleware
    # Shared helper for middlewares that must not add per-request headers
    # to responses that a shared cache may store and replay.
    module PublicCacheCheck
      PUBLIC_CACHE_DIRECTIVE = /(?:\A|,)\s*public\s*(?:,|\z)/i

      # @param headers [Hash{String => String, Array<String>}, nil] The HTTP response headers
      # @return [Boolean] true if the Cache-Control header allows a shared cache to store the response
      def publicly_cacheable?(headers)
        return false unless headers

        cache_control = headers['Cache-Control'] || headers['cache-control']
        return false unless cache_control

        Array(cache_control).any? { |directive| PUBLIC_CACHE_DIRECTIVE.match?(directive) }
      end
    end
  end
end
