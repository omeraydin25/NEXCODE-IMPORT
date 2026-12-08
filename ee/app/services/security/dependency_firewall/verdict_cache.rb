# frozen_string_literal: true

module Security
  module DependencyFirewall
    class VerdictCache
      TTL = 5.minutes

      STATUS_CODES = {
        EnforcementService::SUCCESS_ALLOWED => 'a',
        EnforcementService::SUCCESS_WARNING => 'w',
        EnforcementService::SUCCESS_BLOCKED => 'b'
      }.freeze
      STATUSES = STATUS_CODES.invert.freeze

      Entry = Struct.new(:status, :tracked, :rule_type, :rule_id, :message, :audit_message, :audit_details,
        keyword_init: true)

      # @param project_id [Integer]
      # @param operation [Integer]
      # @param pkg_type [String]
      # @param name [String]
      # @param version [String, nil]
      # @param policy_state [Array] the project's policy checksums and rule flags
      def initialize(project_id:, operation:, pkg_type:, name:, version:, policy_state:)
        @project_id = project_id
        digest = Digest::SHA256.hexdigest([operation, pkg_type, name, version.to_s, *policy_state].join("\0"))[0, 32]
        @key = "dependency_firewall:verdicts:v1:#{project_id}:#{digest}"
      end

      # @return [Entry, nil] nil on a miss, an unreadable entry, or a Redis error
      def read
        value = with_redis { |redis| redis.get(@key) }

        decode(value) if value
      rescue KeyError, TypeError, JSON::ParserError => e
        ::Gitlab::ErrorTracking.track_exception(e, project_id: @project_id)
        nil
      end

      # @param entry [Entry]
      # @param expires_in [Numeric] seconds; nothing is written unless at least a millisecond is left
      # @return [void]
      def write(entry, expires_in:)
        milliseconds = (expires_in * 1000).to_i
        return if milliseconds <= 0

        with_redis { |redis| redis.set(@key, encode(entry), px: milliseconds) }

        nil
      end

      private

      # @yieldparam redis [Redis]
      # @return [Object, nil] the block's value, or nil when Redis is unavailable
      def with_redis
        ::Gitlab::Redis::Cache.with { |redis| yield redis }
      rescue ::Redis::BaseError, ::RedisClient::Error, ::ConnectionPool::TimeoutError => e
        ::Gitlab::ErrorTracking.track_exception(e, project_id: @project_id)
        nil
      end

      # @param entry [Entry]
      # @return [String]
      def encode(entry)
        values = [STATUS_CODES.fetch(entry.status), entry.tracked ? 1 : 0, entry.rule_type, entry.rule_id,
          entry.message, entry.audit_message, entry.audit_details]

        ::Gitlab::Json.dump(values.reverse.drop_while(&:nil?).reverse)
      end

      # @param value [String]
      # @return [Entry]
      # @raise [JSON::ParserError, KeyError, TypeError] when the value is not an encoded verdict, or is a tracked
      #   verdict without its audit event
      def decode(value)
        values = ::Gitlab::Json::SafeParser.parse(value)
        raise TypeError, 'unexpected verdict shape' unless values.is_a?(Array)

        status, tracked, rule_type, rule_id, message, audit_message, audit_details = values
        tracked = tracked == 1
        if tracked && !(audit_message.is_a?(String) && audit_details.is_a?(Hash))
          raise TypeError, 'tracked verdict without an audit event'
        end

        Entry.new(status: STATUSES.fetch(status), tracked: tracked, rule_type: rule_type, rule_id: rule_id,
          message: message, audit_message: audit_message, audit_details: audit_details)
      end
    end
  end
end
