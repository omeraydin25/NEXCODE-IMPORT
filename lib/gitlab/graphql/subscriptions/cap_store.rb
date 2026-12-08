# frozen_string_literal: true

module Gitlab
  module Graphql
    module Subscriptions
      module CapStore
        REFRESH_EVERY = 5.minutes
        MAX_AGE = 15.minutes

        Claim = Struct.new(:token, :redis_keys, :reason) do
          def granted?
            reason.nil?
          end
        end

        class << self
          def claim(subscription:, user_id:, scope_id:, per_scope:, per_user:)
            token = SecureRandom.uuid
            prefix = "graphql_subscription_cap:#{subscription}:user:{#{user_id}}"
            keys = { session_cap_exceeded: "#{prefix}:scope:#{scope_id}", user_cap_exceeded: prefix }
            limits = { session_cap_exceeded: per_scope, user_cap_exceeded: per_user }

            counts = with_redis { |redis| add(redis, keys.values, token) }
            return Claim.new(nil, [], nil) unless counts

            reason = keys.each_key.zip(counts).find { |name, count| count > limits[name] }&.first
            claim = Claim.new(token, keys.values, reason)
            release([claim]) unless claim.granted?
            claim
          end

          def refresh(claims)
            keys = claims.flat_map(&:redis_keys)
            return if keys.empty?

            now = Time.current.to_f

            with_redis do |redis|
              redis.pipelined do |pipeline|
                claims.each do |claim|
                  claim.redis_keys.each do |key|
                    pipeline.zadd(key, now, claim.token, xx: true)
                    pipeline.expire(key, MAX_AGE.to_i)
                  end
                end
              end
            end
          end

          def release(claims)
            claims.each do |claim|
              next if claim.redis_keys.blank?

              with_redis do |redis|
                redis.pipelined { |pipeline| claim.redis_keys.each { |key| pipeline.zrem(key, claim.token) } }
              end
            end
          end

          private

          def add(redis, keys, token)
            now = Time.current.to_f

            replies = redis.pipelined do |pipeline|
              keys.each do |key|
                pipeline.zremrangebyscore(key, '-inf', now - MAX_AGE.to_i)
                pipeline.zadd(key, now, token)
                pipeline.zcard(key)
                pipeline.expire(key, MAX_AGE.to_i)
              end
            end

            replies.each_slice(4).map { |slice| slice[2] } # rubocop:disable Rails/Pluck -- not ActiveRecord
          end

          def with_redis
            Gitlab::Redis::SharedState.with { |redis| yield redis }
          rescue ::Redis::BaseError, ::RedisClient::Error, ::ConnectionPool::TimeoutError => e
            Gitlab::ErrorTracking.track_exception(e)
            nil
          end
        end
      end
    end
  end
end
