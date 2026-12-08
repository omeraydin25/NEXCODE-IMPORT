# frozen_string_literal: true

module Ai
  module ActiveContext
    module Tasks
      class ReplayQueue < ::ActiveContext::Task[1.0]
        include Ai::ActiveContext::Concerns::Loggable

        batched!

        BATCH_SIZE = 10_000

        def required_params
          %w[source_queue_name target_queue_name max_score]
        end

        def execute!
          ::ActiveContext::Redis.with_redis do |redis|
            source_queue.queue_shards.each do |shard_number|
              items = redis.zrangebyscore(
                source_queue.redis_set_key(shard_number),
                '-inf',
                max_score,
                limit: [0, BATCH_SIZE],
                with_scores: true
              )

              next if items.empty?

              specs = items.map { |spec, _| spec }
              batch_min_score = items.first[1]
              batch_max_score = items.last[1]

              target_queue.push(specs)
              source_queue.remove_shard_items(redis, shard_number, batch_min_score, batch_max_score)

              logger.info(build_structured_payload(
                message: 'Replayed queue batch',
                source_queue: source_queue_name,
                target_queue: target_queue_name,
                shard: shard_number,
                replayed: specs.size,
                batch_max_score: batch_max_score,
                max_score: max_score
              ))
            end
          end
        end

        def completed?
          ::ActiveContext::Redis.with_redis do |redis|
            source_queue.queue_shards.none? do |shard_number|
              redis.zcount(
                source_queue.redis_set_key(shard_number),
                '-inf',
                max_score
              ) > 0
            end
          end
        end

        private

        def source_queue
          @source_queue ||= find_queue(source_queue_name)
        end

        def target_queue
          @target_queue ||= find_queue(target_queue_name)
        end

        def find_queue(name)
          queue_classes = [::ActiveContext::DeadQueue] +
            ::ActiveContext::Config.queue_classes +
            ::ActiveContext::Queues.retry_chain

          queue_classes.find { |q| q.queue_name == name }
        end

        def source_queue_name
          params['source_queue_name']
        end

        def target_queue_name
          params['target_queue_name']
        end

        def max_score
          params['max_score']
        end
      end
    end
  end
end
