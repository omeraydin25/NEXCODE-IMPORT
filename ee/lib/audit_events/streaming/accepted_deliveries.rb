# frozen_string_literal: true

module AuditEvents
  module Streaming
    # Records which destinations accepted each event of a NATS batch that is
    # about to be redelivered, so the redelivery skips them and only the
    # destinations that failed receive the events again.
    #
    # Redis failures are logged and never block delivery: an unreadable record
    # means the redelivery goes to every destination again, as before.
    module AcceptedDeliveries
      KEY_FORMAT = 'audit_events:streaming:nats:accepted:%<event_id>s'
      # Matches the stream's retention, so a record never expires before its
      # message, whatever the consumer's redelivery settings are.
      TTL = NatsStreamProvisioner::MAX_AGE

      class << self
        # @param event_ids [Array<String>] stable event IDs of redelivered messages
        # @return [Hash{String => Set<String>}] destination members that already accepted each event
        def for(event_ids)
          return {} if event_ids.empty?

          members = with_redis do |redis|
            ::Gitlab::Redis::ClusterUtil.batch(event_ids, redis) do |pipeline, subset|
              subset.map { |event_id| pipeline.smembers(key(event_id)) }
            end
          end

          event_ids.zip(members).to_h { |event_id, accepted| [event_id, accepted.to_set] }
        rescue ::Redis::BaseError, ::RedisClient::Error => e
          ::Gitlab::ErrorTracking.log_exception(e)
          {}
        end

        # @param event_ids_by_destination [Hash{AuditEvents::ExternallyStreamable => Array<String>}]
        #   event IDs each destination accepted
        # @return [void]
        def record(event_ids_by_destination)
          members_by_event_id = members_by_event_id(event_ids_by_destination)
          return if members_by_event_id.empty?

          with_redis do |redis|
            ::Gitlab::Redis::ClusterUtil.batch(members_by_event_id.to_a, redis) do |pipeline, subset|
              subset.each do |event_id, members|
                pipeline.sadd(key(event_id), members)
                pipeline.expire(key(event_id), TTL.to_i)
              end
            end
          end

          nil
        rescue ::Redis::BaseError, ::RedisClient::Error => e
          ::Gitlab::ErrorTracking.log_exception(e)
          nil
        end

        # @param destination [AuditEvents::ExternallyStreamable]
        # @return [String] the destination ID prefixed with its table, because IDs from the two tables can collide
        def member_for(destination)
          type = destination.respond_to?(:group) ? 'group_destination' : 'instance_destination'

          "#{type}:#{destination.id}"
        end

        private

        def members_by_event_id(event_ids_by_destination)
          event_ids_by_destination.each_with_object(Hash.new { |h, k| h[k] = [] }) do |(destination, event_ids), result|
            member = member_for(destination)
            event_ids.each { |event_id| result[event_id] << member }
          end
        end

        def key(event_id)
          format(KEY_FORMAT, event_id: event_id)
        end

        def with_redis(&block)
          ::Gitlab::Redis::SharedState.with(&block) # rubocop:disable CodeReuse/ActiveRecord -- Redis connection pool, not ActiveRecord
        end
      end
    end
  end
end
