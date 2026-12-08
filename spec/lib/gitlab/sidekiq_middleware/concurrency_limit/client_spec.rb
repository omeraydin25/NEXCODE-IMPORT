# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::SidekiqMiddleware::ConcurrencyLimit::Client, :clean_gitlab_redis_queues, feature_category: :global_search do
  let(:worker_class) do
    Class.new do
      def self.name
        'TestConcurrencyLimitWorker'
      end

      include ApplicationWorker

      concurrency_limit -> { 5 }

      def perform(*)
        self.class.work
      end

      def self.work; end
    end
  end

  before do
    stub_const('TestConcurrencyLimitWorker', worker_class)
    stub_feature_flags(disable_sidekiq_concurrency_limit_middleware_TestConcurrencyLimitWorker: false,
      sidekiq_concurrency_limit_use_free_slots_TestConcurrencyLimitWorker: false)
    stub_feature_flags(sidekiq_concurrency_limit_enqueue_TestConcurrencyLimitWorker: false)
  end

  describe '#call' do
    context 'when the concurrency-limit backlog cannot be read' do
      let(:service) { Gitlab::SidekiqMiddleware::ConcurrencyLimit::ConcurrencyLimitService }
      let(:error) { Redis::CannotConnectError.new('limiter unavailable') }

      before do
        allow(service).to receive(:has_jobs_in_queue?).and_raise(error)
        allow(Gitlab::ErrorTracking).to receive(:track_exception)
        allow(Gitlab::Runtime).to receive(:sidekiq?).and_return(false)
      end

      it 'delivers a web enqueue to the destination queue', :aggregate_failures do
        worker_class.perform_async('foo')

        expect(worker_class.jobs.size).to eq(1)
        expect(Gitlab::ErrorTracking).to have_received(:track_exception)
          .with(error, worker_class: worker_class.name)
      end

      it 'delivers every bulk enqueue to the destination queue', :aggregate_failures do
        worker_class.bulk_perform_async(Array.new(10) { |index| [index] })

        expect(worker_class.jobs.size).to eq(10)
        expect(Gitlab::ErrorTracking).to have_received(:track_exception)
          .with(error, worker_class: worker_class.name).exactly(10).times
      end
    end

    context 'when measuring backlog reads without a local web default', :clean_gitlab_redis_queues_metadata do
      before do
        worker_class.concurrency_limit -> { nil }
        stub_env('GITLAB_SIDEKIQ_MAX_REPLICAS', nil)
        stub_env('SIDEKIQ_CONCURRENCY', nil)
        allow(Gitlab::Runtime).to receive(:sidekiq?).and_return(false)
      end

      it 'skips backlog reads for a single enqueue', :aggregate_failures do
        expect(Gitlab::Redis::ConcurrencyLimit).not_to receive(:with)

        worker_class.perform_async('foo')

        expect(worker_class.jobs.size).to eq(1)
      end

      it 'skips backlog reads for every job in a bulk enqueue', :aggregate_failures do
        expect(Gitlab::Redis::ConcurrencyLimit).not_to receive(:with)

        worker_class.bulk_perform_async(Array.new(10) { |index| [index] })

        expect(worker_class.jobs.size).to eq(10)
      end
    end

    context 'with a published shard default', :clean_gitlab_redis_queues_metadata,
      :clean_gitlab_redis_concurrency_limit do
      let(:service) { Gitlab::SidekiqMiddleware::ConcurrencyLimit::ConcurrencyLimitService }

      let(:default_key) do
        destination, = Gitlab::SidekiqSharding::Router.get_shard_instance(worker_class.get_sidekiq_options['store'])
        "#{service::REDIS_KEY_PREFIX}:{test_concurrency_limit_worker}:default_limit:" \
          "#{worker_class.queue}:#{destination}"
      end

      before do
        stub_feature_flags(sidekiq_concurrency_limit_enqueue_TestConcurrencyLimitWorker: true)
        stub_const('Gitlab::SidekiqMiddleware::ConcurrencyLimit::EnqueueLimit::CACHE',
          Concurrent::Map.new)
        worker_class.concurrency_limit -> { nil }
        stub_env('GITLAB_SIDEKIQ_MAX_REPLICAS', nil)
        stub_env('SIDEKIQ_CONCURRENCY', nil)
        Gitlab::Redis::QueuesMetadata.with { |redis| redis.set(default_key, 5, ex: 330) }
        service.add_to_queue!({ 'class' => worker_class.name, 'args' => [1], 'jid' => 'queued' }, {})
      end

      it 'defers without Sidekiq capacity settings in the enqueueing process', :aggregate_failures do
        expect(worker_class.get_concurrency_limit).to eq(0)

        worker_class.perform_async('foo')

        expect(worker_class.jobs).to be_empty
        expect(service.queue_size(worker_class.name)).to eq(2)
      end

      it 'preserves the original behaviour when the rollout flag is off', :aggregate_failures do
        stub_feature_flags(sidekiq_concurrency_limit_enqueue_TestConcurrencyLimitWorker: false)

        worker_class.perform_async('foo')

        expect(worker_class.jobs.size).to eq(1)
        expect(service.queue_size(worker_class.name)).to eq(1)
      end

      context 'without job deduplication' do
        before do
          worker_class.deduplicate :none
        end

        it 'enqueues when QueuesMetadata is unavailable', :aggregate_failures do
          error = Redis::CannotConnectError.new('unavailable')
          allow(Gitlab::Redis::QueuesMetadata).to receive(:with).and_raise(error)
          allow(Gitlab::ErrorTracking).to receive(:track_exception)

          worker_class.perform_async('foo')

          expect(worker_class.jobs.size).to eq(1)
          expect(service.queue_size(worker_class.name)).to eq(1)
          expect(Gitlab::ErrorTracking).to have_received(:track_exception).with(error, worker_class: worker_class.name)
            .twice
        end

        it 'enqueues when live limits fail after a published-default cache hit', :aggregate_failures do
          Gitlab::SidekiqMiddleware::ConcurrencyLimit::EnqueueLimit.read(worker_class)
          error = Redis::CannotConnectError.new('unavailable')
          allow(Gitlab::Redis::QueuesMetadata).to receive(:with).and_raise(error)
          expect(Gitlab::ErrorTracking).to receive(:track_exception).with(error, worker_class: worker_class.name).once

          worker_class.perform_async('foo')

          expect(worker_class.jobs.size).to eq(1)
          expect(service.queue_size(worker_class.name)).to eq(1)
        end
      end

      it 'shares one published-default read across a bulk enqueue', :aggregate_failures do
        recorder = RedisCommands::Recorder.new(pattern: ':default_limit:') do
          worker_class.bulk_perform_async(Array.new(10) { |index| [index] })
        end

        expect(recorder.log).to contain_exactly(['get', default_key])
        expect(worker_class.jobs).to be_empty
        expect(service.queue_size(worker_class.name)).to eq(11)
      end

      context 'with free-slot admission' do
        before do
          stub_feature_flags(sidekiq_concurrency_limit_use_free_slots_TestConcurrencyLimitWorker: true)
        end

        it 'admits a new job while the worker has room despite the backlog' do
          worker_class.perform_async('foo')

          expect(worker_class.jobs.size).to eq(1)
        end

        it 'defers a new job when the published limit is reached' do
          Gitlab::Redis::QueuesMetadata.with do |redis|
            5.times do |index|
              redis.hset("#{service::REDIS_KEY_PREFIX}:{test_concurrency_limit_worker}:executing",
                "process:#{index}", Time.current.to_i)
            end
          end

          worker_class.perform_async('foo')

          expect(worker_class.jobs).to be_empty
        end
      end

      context 'with a namespace scope' do
        before do
          stub_feature_flags(disable_sidekiq_concurrency_limit_scope_TestConcurrencyLimitWorker: false)
          worker_class.concurrency_limit_scope(:root_namespace, enabled: -> { true }, max_percentage: 0.4)
          service.add_to_queue!({ 'class' => worker_class.name, 'args' => [1], 'jid' => 'scope-queued',
                                 'concurrency_limit_scope' => 'root_namespace:group-1' }, {})
        end

        it 'defers directly behind the same namespace queue', :aggregate_failures do
          Labkit::Context.with_context(root_namespace: 'group-1') { worker_class.perform_async('foo') }

          expect(worker_class.jobs).to be_empty
          expect(service.queue_size(worker_class.name)).to eq(3)
        end

        it 'admits another namespace below the published worker limit' do
          Labkit::Context.with_context(root_namespace: 'group-2') { worker_class.perform_async('foo') }

          expect(worker_class.jobs)
            .to contain_exactly(hash_including('concurrency_limit_scope' => 'root_namespace:group-2'))
        end

        it 'defers another namespace at the published worker limit' do
          Gitlab::Redis::QueuesMetadata.with do |redis|
            5.times do |index|
              redis.hset("#{service::REDIS_KEY_PREFIX}:{test_concurrency_limit_worker}:executing",
                "process:#{index}", '1|root_namespace:group-3')
            end
          end

          Labkit::Context.with_context(root_namespace: 'group-2') { worker_class.perform_async('foo') }

          expect(worker_class.jobs).to be_empty
        end
      end
    end

    context 'with a shard-derived default and a backlog', :clean_gitlab_redis_queues_metadata,
      :clean_gitlab_redis_concurrency_limit do
      let(:service) { Gitlab::SidekiqMiddleware::ConcurrencyLimit::ConcurrencyLimitService }
      let(:enqueue_limit) { Gitlab::SidekiqMiddleware::ConcurrencyLimit::EnqueueLimit }

      before do
        worker_class.concurrency_limit -> { nil }
        worker_class.max_concurrency_limit_percentage 0.4
        stub_feature_flags(sidekiq_concurrency_limit_use_free_slots_TestConcurrencyLimitWorker: true)
        stub_env('GITLAB_SIDEKIQ_MAX_REPLICAS', 5)
        stub_env('SIDEKIQ_CONCURRENCY', 1)
        allow(Gitlab::Runtime).to receive(:sidekiq?).and_return(true)
        allow(Sidekiq.default_configuration.default_capsule).to receive(:queues).and_return([worker_class.queue])
        service.add_to_queue!({ 'class' => worker_class.name, 'args' => [1], 'jid' => 'queued' }, {})
        Gitlab::Redis::QueuesMetadata.with do |redis|
          3.times do |index|
            redis.hset("#{service::REDIS_KEY_PREFIX}:{test_concurrency_limit_worker}:executing",
              "process:#{index}", Time.current.to_i)
          end
        end
      end

      it 'defers from a Sidekiq process serving the worker queue', :aggregate_failures do
        expect(Sidekiq.default_configuration.queues).to include(worker_class.queue)

        worker_class.perform_async('foo')

        expect(worker_class.jobs).to be_empty
        expect(service.queue_size(worker_class.name)).to eq(2)
      end

      it 'enqueues from a Sidekiq process on another shard', :aggregate_failures do
        allow(Sidekiq.default_configuration.default_capsule).to receive(:queues).and_return(['other_queue'])

        worker_class.perform_async('foo')

        expect(worker_class.jobs.size).to eq(1)
        expect(service.queue_size(worker_class.name)).to eq(1)
      end

      context 'when promoting a scheduled job', :allow_unrouted_sidekiq_calls do
        before do
          allow(Sidekiq.default_configuration.default_capsule).to receive(:queues).and_return(['other_queue'])
          allow(enqueue_limit).to receive(:read).with(worker_class).and_return(5)
          stub_feature_flags(sidekiq_concurrency_limit_enqueue_TestConcurrencyLimitWorker: true)
          allow(Gitlab::SidekiqSharding::Router).to receive(:enabled?).and_return(true)
        end

        def promote_job
          Sidekiq::Testing.disable! do
            worker_class.perform_in(2.minutes, 'foo')
            travel 3.minutes
            Gitlab::SidekiqSharding::ScheduledEnq.new(Sidekiq.default_configuration).enqueue_jobs(['schedule'])
          end
        end

        it 'uses the destination limit instead of the promoting shard capacity', :aggregate_failures do
          promote_job

          expect(Sidekiq::Queue.new(worker_class.queue).size).to eq(1)
          expect(service.queue_size(worker_class.name)).to eq(1)
        end

        it 'defers at the destination limit', :aggregate_failures do
          allow(enqueue_limit).to receive(:read).with(worker_class).and_return(3)

          promote_job

          expect(Sidekiq::Queue.new(worker_class.queue).size).to eq(0)
          expect(service.queue_size(worker_class.name)).to eq(2)
        end

        it 'enqueues when the publication is missing', :aggregate_failures do
          allow(enqueue_limit).to receive(:read).with(worker_class).and_return(nil)

          promote_job

          expect(Sidekiq::Queue.new(worker_class.queue).size).to eq(1)
          expect(service.queue_size(worker_class.name)).to eq(1)
        end

        it 'enqueues without reading publications when the rollout is disabled', :aggregate_failures do
          stub_feature_flags(sidekiq_concurrency_limit_enqueue_TestConcurrencyLimitWorker: false)
          expect(enqueue_limit).not_to receive(:read)

          promote_job

          expect(Sidekiq::Queue.new(worker_class.queue).size).to eq(1)
          expect(service.queue_size(worker_class.name)).to eq(1)
        end
      end
    end

    context 'with an override on an otherwise unlimited worker', :clean_gitlab_redis_queues_metadata do
      let(:manager) do
        Gitlab::SidekiqMiddleware::ConcurrencyLimit::LimitManager.new(
          worker_name: worker_class.name,
          prefix: Gitlab::SidekiqMiddleware::ConcurrencyLimit::ConcurrencyLimitService::REDIS_KEY_PREFIX
        )
      end

      before do
        allow(Gitlab::Runtime).to receive(:sidekiq?).and_return(true)
        allow(worker_class).to receive(:get_concurrency_limit).and_return(0)
        allow(Gitlab::SidekiqMiddleware::ConcurrencyLimit::ConcurrencyLimitService)
          .to receive(:has_jobs_in_queue?).with(worker_class.name).and_return(true)
        manager.set_override_limit!(2)
      end

      it 'defers a Sidekiq enqueue using the override' do
        expect(Gitlab::SidekiqMiddleware::ConcurrencyLimit::ConcurrencyLimitService).not_to receive(:current_limit)

        worker_class.perform_async('foo')

        expect(worker_class.jobs).to be_empty
      end

      it 'preserves the web short-circuit without reading the backlog or override' do
        allow(Gitlab::Runtime).to receive(:sidekiq?).and_return(false)
        expect(Gitlab::SidekiqMiddleware::ConcurrencyLimit::ConcurrencyLimitService)
          .not_to receive(:has_jobs_in_queue?)
        expect(Gitlab::SidekiqMiddleware::ConcurrencyLimit::ConcurrencyLimitService).not_to receive(:enqueue_limit)

        worker_class.perform_async('foo')

        expect(worker_class.jobs.size).to eq(1)
      end
    end

    context 'when the worker class cannot be resolved' do
      it 'schedules the job' do
        middleware = Gitlab::SidekiqMiddleware::ConcurrencyLimit::Middleware.new('UnknownWorker', { 'args' => [] })

        expect(Gitlab::SidekiqMiddleware::ConcurrencyLimit::ConcurrencyLimitService)
          .not_to receive(:has_jobs_in_queue?)
        expect(Gitlab::SidekiqMiddleware::ConcurrencyLimit::ConcurrencyLimitService).not_to receive(:add_to_queue!)
        expect { |block| middleware.schedule(&block) }.to yield_control
      end
    end

    context 'when feature flag is disabled' do
      before do
        stub_feature_flags(sidekiq_concurrency_limit_middleware: false)
      end

      it 'schedules the job' do
        expect(Gitlab::SidekiqMiddleware::ConcurrencyLimit::ConcurrencyLimitService).not_to receive(:add_to_queue!)

        TestConcurrencyLimitWorker.perform_async('foo')

        expect(TestConcurrencyLimitWorker.jobs.size).to eq(1)
      end
    end

    context 'when per worker feature flag is enabled' do
      before do
        stub_feature_flags(disable_sidekiq_concurrency_limit_middleware_TestConcurrencyLimitWorker: true)
      end

      it 'schedules the job' do
        expect(Gitlab::SidekiqMiddleware::ConcurrencyLimit::ConcurrencyLimitService).not_to receive(:add_to_queue!)

        TestConcurrencyLimitWorker.perform_async('foo')

        expect(TestConcurrencyLimitWorker.jobs.size).to eq(1)
      end
    end

    context 'when the worker has a concurrency limit scope', :clean_gitlab_redis_queues_metadata,
      :clean_gitlab_redis_concurrency_limit do
      let(:service) { Gitlab::SidekiqMiddleware::ConcurrencyLimit::ConcurrencyLimitService }
      let(:executing_key) { "#{service::REDIS_KEY_PREFIX}:{test_concurrency_limit_worker}:executing" }

      def perform_async_for(group)
        Labkit::Context.with_context(root_namespace: group) { TestConcurrencyLimitWorker.perform_async(1) }
      end

      before do
        stub_feature_flags(disable_sidekiq_concurrency_limit_scope_TestConcurrencyLimitWorker: false)
        worker_class.concurrency_limit_scope(:root_namespace, enabled: -> { true }, max_percentage: 0.4)
        service.add_to_queue!({ 'class' => worker_class.name, 'args' => [1], 'jid' => 'queued',
                                'concurrency_limit_scope' => 'root_namespace:group-1' }, {})
      end

      it 'schedules jobs of other scopes despite the queued job, storing their scope key' do
        expect(service).not_to receive(:add_to_queue!)

        perform_async_for('group-2')

        expect(TestConcurrencyLimitWorker.jobs)
          .to contain_exactly(hash_including('concurrency_limit_scope' => 'root_namespace:group-2'))
      end

      it 'defers jobs of a scope with queued jobs behind them' do
        expect(service).to receive(:add_to_queue!)
          .with(hash_including('concurrency_limit_scope' => 'root_namespace:group-1'), anything)

        perform_async_for('group-1')

        expect(TestConcurrencyLimitWorker.jobs).to be_empty
      end

      it 'does not defer scheduled jobs of a scope with queued jobs' do
        Labkit::Context.with_context(root_namespace: 'group-1') { TestConcurrencyLimitWorker.perform_in(10, 1) }

        expect(TestConcurrencyLimitWorker.jobs.size).to eq(1)
      end

      context 'when the worker is at its limit' do
        before do
          Gitlab::Redis::QueuesMetadata.with do |r|
            5.times { |i| r.hset(executing_key, "p:tid:#{i}", '1|root_namespace:group-3') }
          end
        end

        it 'defers jobs of every scope behind the queued ones' do
          perform_async_for('group-2')

          expect(TestConcurrencyLimitWorker.jobs).to be_empty
        end
      end

      context 'when the scope is not enabled' do
        before do
          allow(worker_class.get_concurrency_limit_scope[:enabled]).to receive(:call).and_return(false)
        end

        it 'defers the job behind the queued ones' do
          perform_async_for('group-2')

          expect(TestConcurrencyLimitWorker.jobs).to be_empty
        end
      end

      context 'when the worker also uses free slots' do
        before do
          stub_feature_flags(sidekiq_concurrency_limit_use_free_slots_TestConcurrencyLimitWorker: true)
        end

        it 'still defers jobs of a scope with queued jobs while the worker is below its limit' do
          expect(service).not_to receive(:free_slot_over_the_limit?)

          perform_async_for('group-1')

          expect(TestConcurrencyLimitWorker.jobs).to be_empty
        end
      end
    end

    context 'when the worker uses free slots', :clean_gitlab_redis_queues_metadata,
      :clean_gitlab_redis_concurrency_limit do
      include ConcurrencyLimitHelpers

      let(:service) { Gitlab::SidekiqMiddleware::ConcurrencyLimit::ConcurrencyLimitService }

      before do
        stub_feature_flags(sidekiq_concurrency_limit_use_free_slots_TestConcurrencyLimitWorker: true)
      end

      it 'schedules the job despite queued jobs while the worker is below its limit' do
        defer_job(worker_class.name)
        fill_executing_slots(worker_class.name, 4)

        expect(service).not_to receive(:add_to_queue!)

        TestConcurrencyLimitWorker.perform_async('foo')

        expect(TestConcurrencyLimitWorker.jobs.size).to eq(1)
      end

      it 'defers the job behind queued jobs when the worker is at its limit' do
        defer_job(worker_class.name)
        fill_executing_slots(worker_class.name, 5)

        expect(service).to receive(:add_to_queue!).once

        TestConcurrencyLimitWorker.perform_async('foo')

        expect(TestConcurrencyLimitWorker.jobs).to be_empty
      end

      it 'schedules the job at the limit when no job is queued' do
        fill_executing_slots(worker_class.name, 5)

        TestConcurrencyLimitWorker.perform_async('foo')

        expect(TestConcurrencyLimitWorker.jobs.size).to eq(1)
      end
    end

    context 'when there are jobs in the queue' do
      before do
        allow(::Gitlab::SidekiqMiddleware::ConcurrencyLimit::ConcurrencyLimitService).to receive(:has_jobs_in_queue?)
                                                                                           .and_return(true)
      end

      it 'defers the job' do
        expect(Gitlab::SidekiqMiddleware::ConcurrencyLimit::ConcurrencyLimitService).to receive(:add_to_queue!).once

        TestConcurrencyLimitWorker.perform_async('foo')

        expect(TestConcurrencyLimitWorker.jobs.size).to eq(0)
      end

      it 'does not defer scheduled jobs' do
        expect(Gitlab::SidekiqMiddleware::ConcurrencyLimit::ConcurrencyLimitService).not_to receive(:add_to_queue!)

        TestConcurrencyLimitWorker.perform_in(10, 'foo')
      end
    end
  end
end
