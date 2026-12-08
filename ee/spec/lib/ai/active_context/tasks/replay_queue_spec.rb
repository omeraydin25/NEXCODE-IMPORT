# frozen_string_literal: true

require 'spec_helper'
require_relative 'shared_examples'

RSpec.describe Ai::ActiveContext::Tasks::ReplayQueue, feature_category: :semantic_code_search do
  let_it_be(:connection) { create(:ai_active_context_connection, :elasticsearch) }
  let_it_be(:params) do
    { 'source_queue_name' => 'dead_queue', 'target_queue_name' => 'retry_queue', 'max_score' => 100.0 }
  end

  let(:task_record) do
    create(:ai_active_context_task, connection: connection, name: described_class.to_s, params: params)
  end

  let(:task) { described_class.new(task_record) }

  it_behaves_like 'a batched active context task' do
    let(:required_params) { params }
  end

  describe '#execute!' do
    let(:redis) { ::Gitlab::Redis::Cache.redis }
    let(:logger) { instance_double(::Gitlab::ActiveContext::Logger, info: nil) }

    before do
      allow(::ActiveContext::Redis).to receive(:with_redis).and_yield(redis)
      allow(::ActiveContext::Config).to receive_messages(logger: logger, queue_classes: [])
      redis.del(::ActiveContext::DeadQueue.redis_set_key(0))
    end

    context 'when the dead queue is empty' do
      it 'does not push anything to the target queue' do
        expect(::ActiveContext::RetryQueue).not_to receive(:push)

        task.execute!
      end
    end

    context 'when the dead queue has items within max_score' do
      let(:items) { [['ref:1', 10.0], ['ref:2', 20.0], ['ref:3', 30.0]] }

      before do
        items.each do |spec, score|
          redis.zadd(::ActiveContext::DeadQueue.redis_set_key(0), score, spec)
        end
      end

      it 'pushes specs to the target queue' do
        expect(::ActiveContext::RetryQueue).to receive(:push).with(%w[ref:1 ref:2 ref:3])

        task.execute!
      end

      context 'when the target is a later retry chain stage' do
        let_it_be(:params) do
          { 'source_queue_name' => 'dead_queue', 'target_queue_name' => 'third_retry_queue', 'max_score' => 100.0 }
        end

        it 'pushes specs to that stage' do
          expect(::ActiveContext::ThirdRetryQueue).to receive(:push).with(%w[ref:1 ref:2 ref:3])

          task.execute!
        end
      end

      it 'removes the items from the dead queue' do
        task.execute!

        expect(redis.zcard(::ActiveContext::DeadQueue.redis_set_key(0))).to eq(0)
      end

      it 'logs the replayed batch' do
        expect(logger).to receive(:info).with(hash_including(
          'message' => 'Replayed queue batch',
          'source_queue' => 'dead_queue',
          'target_queue' => 'retry_queue',
          'shard' => 0,
          'replayed' => 3
        ))

        task.execute!
      end
    end

    context 'when there are items beyond max_score' do
      before do
        redis.zadd(::ActiveContext::DeadQueue.redis_set_key(0), 50.0, 'ref:within')
        redis.zadd(::ActiveContext::DeadQueue.redis_set_key(0), 200.0, 'ref:beyond')
      end

      it 'only pushes items within max_score' do
        expect(::ActiveContext::RetryQueue).to receive(:push).with(['ref:within'])

        task.execute!
      end

      it 'leaves items beyond max_score in the dead queue' do
        task.execute!

        remaining = redis.zrangebyscore(::ActiveContext::DeadQueue.redis_set_key(0), '-inf', '+inf')
        expect(remaining).to eq(['ref:beyond'])
      end
    end
  end

  describe '#completed?' do
    let(:redis) { ::Gitlab::Redis::Cache.redis }

    before do
      allow(::ActiveContext::Redis).to receive(:with_redis).and_yield(redis)
      redis.del(::ActiveContext::DeadQueue.redis_set_key(0))
    end

    context 'when there are no items within max_score' do
      it { expect(task.completed?).to be(true) }
    end

    context 'when there are items within max_score' do
      before do
        redis.zadd(::ActiveContext::DeadQueue.redis_set_key(0), 50.0, 'ref:1')
      end

      it { expect(task.completed?).to be(false) }
    end

    context 'when items exist only beyond max_score' do
      before do
        redis.zadd(::ActiveContext::DeadQueue.redis_set_key(0), 200.0, 'ref:beyond')
      end

      it { expect(task.completed?).to be(true) }
    end
  end

  context 'when the source is the retry queue' do
    let_it_be(:params) do
      { 'source_queue_name' => 'retry_queue', 'target_queue_name' => 'retry_queue', 'max_score' => 1000.0 }
    end

    let(:redis) { ::Gitlab::Redis::Cache.redis }
    let(:queue) { ::ActiveContext::RetryQueue }
    let(:refs) { (1..10).map { |i| ["ref:#{i}", i.to_f] } }

    def retry_queue_contents
      queue.queue_shards.index_with { |shard| redis.zrange(queue.redis_set_key(shard), 0, -1, with_scores: true) }
    end

    before do
      allow(::ActiveContext::Redis).to receive(:with_redis).and_yield(redis)
      allow(::ActiveContext::Config).to receive_messages(
        logger: instance_double(::Gitlab::ActiveContext::Logger, info: nil), queue_classes: []
      )
      allow(queue).to receive(:number_of_shards).and_return(4)

      queue.queue_shards.each { |shard| redis.del(queue.redis_set_key(shard)) }
      redis.zadd(queue.redis_set_key(0), (refs + [['ref:new', 2000.0]]).map { |ref, score| [score, ref] })
    end

    it 'spreads the refs up to max_score across the shards without losing any' do
      task.execute!

      contents = retry_queue_contents

      expect(contents.values.flatten(1).map(&:first)).to match_array(refs.map(&:first) + ['ref:new'])
      expect(contents.count { |_shard, items| items.present? }).to be > 1
    end

    it 'does not move the refs above max_score' do
      task.execute!

      expect(redis.zscore(queue.redis_set_key(0), 'ref:new')).to eq(2000.0)
    end

    it 'completes after one run' do
      task.execute!

      expect(task.completed?).to be(true)
    end
  end
end
