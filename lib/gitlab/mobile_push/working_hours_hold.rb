# frozen_string_literal: true

module Gitlab
  module MobilePush
    # Users whose mobile pushes are paused outside their working hours, scored
    # with the moment their window next opens, and the ids of the to-dos held
    # for each of them. Redis is all the state: the summary carries no count,
    # and user_preferences must not take a write per skipped push.
    class WorkingHoursHold
      RESUME_SET = 'mobile_push:working_hours:resume'
      HELD_TODOS_KEY = 'mobile_push:working_hours:held_todos:%d'
      # Resume times lie within a week, so the keys outlive the latest one. A
      # sender down for longer would only find summaries too stale to send.
      RESUME_SET_TTL = 8.days

      class << self
        # Recording again moves the user to the new resume time and adds the
        # to-dos to those already held. The ids go first, so a claim racing
        # with the record sees the new to-do; the entry it leaves without ids falls back to the count.
        def record(user_id, resume_at, todo_ids: [])
          Gitlab::Redis::SharedState.with do |redis|
            if todo_ids.present?
              key = held_todos_key(user_id)

              redis.multi do |multi|
                multi.sadd(key, todo_ids)
                multi.expire(key, RESUME_SET_TTL.to_i)
              end
            end

            redis.multi do |multi|
              multi.zadd(RESUME_SET, resume_at.to_i, user_id)
              multi.expire(RESUME_SET, RESUME_SET_TTL.to_i)
            end
          end
        end

        # User ids whose window has opened by `now`, at most `limit`.
        def due_user_ids(now, limit:)
          Gitlab::Redis::SharedState.with do |redis|
            redis.zrangebyscore(RESUME_SET, 0, now.to_i, limit: [0, limit]).map(&:to_i)
          end
        end

        # Removes the user from the wake-up list and returns the held to-do
        # ids, empty for a hold recorded without them. Nil when another run
        # claimed the user first, so two overlapping runs cannot both send.
        def claim(user_id)
          Gitlab::Redis::SharedState.with do |redis|
            removed = redis.zrem(RESUME_SET, user_id)
            next unless removed == true || removed == 1

            key = held_todos_key(user_id)
            todo_ids, _deleted = redis.multi do |multi|
              multi.smembers(key)
              multi.del(key)
            end

            todo_ids.map(&:to_i)
          end
        end

        private

        def held_todos_key(user_id)
          format(HELD_TODOS_KEY, user_id)
        end
      end
    end
  end
end
