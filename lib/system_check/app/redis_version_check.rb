# frozen_string_literal: true

require 'redis'

module SystemCheck
  module App
    class RedisVersionCheck < SystemCheck::BaseCheck
      # Redis 6 must keep working through 19.10: https://gitlab.com/gitlab-org/gitlab/-/work_items/640794
      MIN_REDIS_VERSION = '6.0.0'
      RECOMMENDED_REDIS_VERSION = "7.2.0"
      set_name 'Redis instances'

      # Settings that decide which server a Redis instance connects to and how it
      # authenticates. The database number isn't one, so instances that differ
      # only in it are checked once.
      CONNECTION_KEYS = %i[
        host port path username ssl ssl_params name sentinels sentinel_username sentinel_password nodes
      ].freeze

      def multi_check
        say ''
        failed = false
        groups = connection_groups

        groups.each do |instances|
          label = groups.one? ? 'All instances' : instances.map(&:store_name).join(', ')
          print "#{label} ... " # rubocop:disable Rails/Output -- system check CLI output

          version, user = server_details(instances.first)
          error = version_error(version)

          if error
            failed = true
            say Rainbow("FAIL: #{error}").red
          else
            say Rainbow("OK (Redis #{version}#{", as #{user}" if user})").green
          end
        rescue StandardError => e
          failed = true
          say Rainbow("FAIL: #{e.message}").red
        end

        show_error if failed
      end

      def show_error
        try_fixing_it(
          'Check the connection settings, credentials, and version of the Redis instances that failed.'
        )
        for_more_information(
          'doc/administration/redis/_index.md',
          'doc/administration/redis/replication_and_failover_external.md#requirements'
        )
        fix_and_rerun
      end

      private

      def connection_groups
        Gitlab::Redis::ALL_CLASSES.select(&:active?).group_by { |redis| connection_key(redis.params) }.values
      end

      # @note A credentials provider builds a new callable password per instance,
      #   so compare its descriptor. The password is only compared, never printed.
      def connection_key(params)
        credentials_provider = params.dig(:custom, :credentials_provider)
        key = params.slice(*CONNECTION_KEYS).merge(auth: credentials_provider || params[:password])
        key[:ssl_params] = comparable_ssl_params(key[:ssl_params]) if key[:ssl_params]
        key
      end

      # @note The client certificate and key are loaded as OpenSSL objects, which
      #   don't compare equal when read twice from the same file.
      def comparable_ssl_params(ssl_params)
        ssl_params.transform_values { |value| value.respond_to?(:to_der) ? value.to_der : value }
      end

      def server_details(redis_class)
        redis_class.with { |redis| [redis_version(redis), whoami(redis)] }
      end

      # @note A Redis Cluster returns one raw INFO reply per node, so report the
      #   lowest version across the nodes.
      def redis_version(redis)
        versions = Array.wrap(redis.info).filter_map do |reply|
          reply.is_a?(Hash) ? reply['redis_version'] : reply.to_s[/^redis_version:(\S+)/, 1]
        end

        versions.min_by { |version| Gem::Version.new(version) }
      end

      # @note ACL WHOAMI can be unavailable, for example on a managed Redis that
      #   restricts ACL commands, even when the connection works.
      def whoami(redis)
        redis.call('ACL', 'WHOAMI')
      rescue StandardError
        nil
      end

      def version_error(version)
        if !version
          "Could not retrieve the Redis version. Please check if your settings are correct"
        elsif Gem::Version.new(version) < Gem::Version.new(MIN_REDIS_VERSION)
          "Your Redis version #{version} is not supported anymore. Update your Redis server to a version >= #{RECOMMENDED_REDIS_VERSION}"
        elsif Gem::Version.new(version) < Gem::Version.new(RECOMMENDED_REDIS_VERSION)
          "Your Redis version #{version} has reached end-of-life (EOL). Update your Redis server to a version >= #{RECOMMENDED_REDIS_VERSION}"
        end
      end
    end
  end
end
