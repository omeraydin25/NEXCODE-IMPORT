# frozen_string_literal: true

module Security
  module DependencyFirewall
    class PackageMetadataCache
      TTL = 5.minutes

      Entry = Struct.new(:license_names, :vulnerabilities, :malicious_packages, :expires_at, keyword_init: true)

      # @param root_namespace_id [Integer]
      # @param purl_type [String]
      # @param name [String]
      # @param version [String, nil]
      def initialize(root_namespace_id:, purl_type:, name:, version:)
        @purl_type = purl_type
        digest = Digest::SHA256.hexdigest([name, version.to_s].join("\0"))[0, 32]
        @key = "dependency_firewall:package_metadata:v2:#{root_namespace_id}:#{purl_type}:#{digest}"
      end

      # @return [Entry, nil] nil on a miss, an unreadable entry, or a Redis error. The entry's expires_at is
      #   when the cached copy expires, or now when Redis reports no expiry.
      def read
        value, expires_in_ms = with_redis do |redis|
          redis.pipelined do |pipeline|
            pipeline.get(@key)
            pipeline.pttl(@key)
          end
        end
        return unless value

        decode(value).tap { |entry| entry.expires_at = Time.current + ([expires_in_ms, 0].max / 1000.0) }
      rescue TypeError, JSON::ParserError => e
        ::Gitlab::ErrorTracking.track_exception(e, purl_type: @purl_type)
        nil
      end

      # @param metadata [Entry]
      # @return [ActiveSupport::TimeWithZone] the expiry the cached copy was given
      def write(metadata)
        expires_at = TTL.from_now
        with_redis { |redis| redis.set(@key, encode(metadata), ex: TTL.to_i) }

        expires_at
      end

      private

      # @yieldparam redis [Redis]
      # @return [Object, nil] the block's value, or nil when Redis is unavailable
      def with_redis
        ::Gitlab::Redis::Cache.with { |redis| yield redis }
      rescue ::Redis::BaseError, ::RedisClient::Error, ::ConnectionPool::TimeoutError => e
        ::Gitlab::ErrorTracking.track_exception(e, purl_type: @purl_type)
        nil
      end

      # @param metadata [Entry]
      # @return [String]
      def encode(metadata)
        ::Gitlab::Json.dump([
          metadata.license_names,
          metadata.vulnerabilities.map { |vulnerability| vulnerability.values_at(:id, :severity) },
          metadata.malicious_packages.flat_map { |package| package.values_at(:advisory_xid) }
        ])
      end

      # @param value [String]
      # @return [Entry]
      # @raise [JSON::ParserError, TypeError] when the value is not JSON holding three arrays
      def decode(value)
        license_names, vulnerabilities, malicious_packages = ::Gitlab::Json::SafeParser.parse(value)
        raise TypeError, 'unexpected package metadata shape' unless
          [license_names, vulnerabilities, malicious_packages].all?(Array)

        Entry.new(
          license_names: license_names,
          vulnerabilities: vulnerabilities.map { |id, severity| { id: id, severity: severity } },
          malicious_packages: malicious_packages.map { |advisory_xid| { advisory_xid: advisory_xid } }
        )
      end
    end
  end
end
