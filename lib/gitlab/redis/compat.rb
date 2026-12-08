# frozen_string_literal: true

module Gitlab
  module Redis
    # Lua versions of commands and options newer than Redis 6.0, as Redis 6 must keep working through 19.10.
    # See https://gitlab.com/gitlab-org/gitlab/-/work_items/640794. Go back to the native commands after that.
    #
    # Uses EVAL, not EVALSHA, as a NOSCRIPT error inside MULTI only shows up in the EXEC result.
    module Compat
      # TTL is -1 for a key with no expiry.
      EXPIRE_NX_SCRIPT = <<~LUA
        if redis.call('TTL', KEYS[1]) == -1 then
          return redis.call('EXPIRE', KEYS[1], ARGV[1])
        end
        return 0
      LUA

      # PTTL, not TTL: TTL is rounded to seconds, while EXPIRE GT compares milliseconds.
      EXPIRE_NX_OR_GT_SCRIPT = <<~LUA
        if redis.call('PTTL', KEYS[1]) < tonumber(ARGV[1]) * 1000 then
          return redis.call('EXPIRE', KEYS[1], ARGV[1])
        end
        return 0
      LUA

      ZADD_GT_SCRIPT = <<~LUA
        local current = redis.call('ZSCORE', KEYS[1], ARGV[2])
        if current and tonumber(ARGV[1]) <= tonumber(current) then
          return 0
        end
        return redis.call('ZADD', KEYS[1], ARGV[1], ARGV[2])
      LUA

      SET_GET_SCRIPT = <<~LUA
        local previous = redis.call('GET', KEYS[1])
        redis.call('SET', KEYS[1], ARGV[1], 'EX', ARGV[2])
        return previous
      LUA

      # A missing member gives false, which Redis returns as nil.
      ZMSCORE_SCRIPT = <<~LUA
        local scores = {}
        for i, member in ipairs(ARGV) do
          scores[i] = redis.call('ZSCORE', KEYS[1], member)
        end
        return scores
      LUA

      class << self
        # @note Same as `EXPIRE key ttl NX` (Redis 7.0): sets the TTL only on a key with no expiry.
        # @param redis [Redis, Redis::PipelinedConnection] a connection, pipeline or transaction
        # @param key [String]
        # @param ttl [Integer] seconds
        # @return [Integer] 1 if the TTL was set, 0 otherwise (or a future in a pipeline)
        def nx(redis, key, ttl)
          redis.eval(EXPIRE_NX_SCRIPT, keys: [key], argv: [ttl.to_i])
        end

        # @note Same as `EXPIRE key ttl NX` then `EXPIRE key ttl GT` (Redis 7.0): sets the TTL on a key
        #   with no expiry, or extends it, but never shortens it.
        # @param redis [Redis, Redis::PipelinedConnection] a connection, pipeline or transaction
        # @param key [String]
        # @param ttl [Integer] seconds
        # @return [Integer] 1 if the TTL was set, 0 otherwise (or a future in a pipeline)
        def nx_or_gt(redis, key, ttl)
          redis.eval(EXPIRE_NX_OR_GT_SCRIPT, keys: [key], argv: [ttl.to_i])
        end

        # @note Same as `ZADD key GT score member` (Redis 6.2): adds a new member, or raises the score
        #   of an existing one, but never lowers it.
        # @param redis [Redis, Redis::PipelinedConnection] a connection, pipeline or transaction
        # @param key [String]
        # @param score [Numeric]
        # @param member [String, Integer]
        # @return [Integer] 1 if the member was added, 0 otherwise (or a future in a pipeline)
        def zadd_gt(redis, key, score, member)
          redis.eval(ZADD_GT_SCRIPT, keys: [key], argv: [score, member])
        end

        # @note Same as `SET key value EX ttl GET` (Redis 6.2): sets the value and its TTL, and returns the
        #   previous value.
        # @param redis [Redis, Redis::PipelinedConnection] a connection, pipeline or transaction
        # @param key [String]
        # @param value [String]
        # @param ttl [Integer] seconds
        # @return [String, nil] the previous value, nil for a missing key (or a future in a pipeline)
        def set_get(redis, key, value, ttl)
          redis.eval(SET_GET_SCRIPT, keys: [key], argv: [value, ttl.to_i])
        end

        # @note Same as `ZMSCORE key member...` (Redis 6.2). Takes a connection only, as the scores
        #   are converted to floats after the reply.
        # @param redis [Redis] a connection
        # @param key [String]
        # @param members [Array<String, Integer>]
        # @return [Array<Float, nil>] the score of each member, nil for a missing one
        def zmscore(redis, key, members)
          redis.eval(ZMSCORE_SCRIPT, keys: [key], argv: members).map(&::Redis::Commands::Floatify)
        end
      end
    end
  end
end
