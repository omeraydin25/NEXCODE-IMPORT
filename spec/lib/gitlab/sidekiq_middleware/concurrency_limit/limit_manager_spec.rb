# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::SidekiqMiddleware::ConcurrencyLimit::LimitManager, :clean_gitlab_redis_queues_metadata,
  feature_category: :scalability do
  let(:worker_class) do
    Class.new do
      def self.name
        'DummyWorker'
      end

      include ApplicationWorker
    end
  end

  let(:worker_name) { worker_class.name }
  let(:redis_key_prefix) { 'random_prefix' }
  let(:key) { "#{redis_key_prefix}:{#{worker_name.underscore}}:current_limit" }
  let(:override_key) { "#{redis_key_prefix}:{#{worker_name.underscore}}:override_limit" }

  before do
    stub_const(worker_name, worker_class)
    allow(worker_class).to receive(:get_concurrency_limit).and_return(10)
    stub_feature_flags(disable_sidekiq_concurrency_limit_middleware_DummyWorker: false)
  end

  subject(:service) { described_class.new(worker_name: worker_name, prefix: redis_key_prefix) }

  describe '#current_limit' do
    before do
      stub_const(worker_name, worker_class)
      allow(worker_class).to receive(:get_concurrency_limit).and_return(10)
    end

    context 'when no value has been set before' do
      it 'returns the max limit value from worker attribute' do
        expect(service.current_limit).to eq(10)
      end
    end

    context 'when a value has been set before' do
      before do
        with_redis do |r|
          r.set(key, 5, ex: described_class::TTL)
        end
      end

      it 'returns the value set in Redis' do
        expect(service.current_limit).to eq(5)
      end
    end

    context 'with undefined worker' do
      before do
        hide_const(worker_name)
      end

      it 'returns 0' do
        expect(service.current_limit).to eq(0)
      end
    end
  end

  describe '#resolve_current_limit' do
    def resolve(limits = %w[3 5])
      service.resolve_current_limit { limits }
    end

    it 'returns the limit from the values the block reads, without reading Redis itself' do
      expect(Gitlab::Redis::QueuesMetadata).not_to receive(:with)

      expect(resolve).to eq(3)
    end

    it 'returns the worker default when neither limit is set' do
      expect(resolve([nil, nil])).to eq(10)
    end

    it 'evaluates the worker default once' do
      expect(worker_class).to receive(:get_concurrency_limit).once.and_return(10)

      resolve
    end

    it 'reads stored limits for an unlimited worker, which an override can still limit' do
      allow(worker_class).to receive(:get_concurrency_limit).and_return(0)

      expect(resolve).to eq(3)
    end

    it 'passes the worker default to the block' do
      expect { |block| service.resolve_current_limit(&block) }.to yield_with_args(10)
    end

    it 'reads the stored limits itself when the block returns nil' do
      with_redis { |r| r.set(override_key, 3) }

      expect(service.resolve_current_limit { nil }).to eq(3)
    end

    it 'keeps a paused worker paused without calling the block' do
      allow(worker_class).to receive(:get_concurrency_limit).and_return(-1)

      expect { |block| expect(service.resolve_current_limit(&block)).to eq(-1) }.not_to yield_control
    end

    it 'returns 0 without calling the block when execution tracking is disabled' do
      # get_concurrency_limit returns 0 when the global flag is off
      allow(worker_class).to receive(:get_concurrency_limit).and_return(0)
      stub_feature_flags(sidekiq_concurrency_limit_middleware: false)

      expect { |block| expect(service.resolve_current_limit(&block)).to eq(0) }.not_to yield_control
    end

    it 'returns 0 without calling the block for an undefined worker' do
      hide_const(worker_name)

      expect { |block| expect(service.resolve_current_limit(&block)).to eq(0) }.not_to yield_control
    end

    it 'matches #current_limit' do
      with_redis do |r|
        r.set(override_key, 3)
        r.set(key, 5)
      end

      expect(resolve(with_redis { |r| r.mget(override_key, key) })).to eq(service.current_limit)
    end
  end

  describe '#pipeline_limits' do
    it 'reads the override and adaptive limits, in that order' do
      with_redis do |r|
        r.set(override_key, 3)
        r.set(key, 5)
      end
      limits = nil

      with_redis { |r| r.pipelined { |pipeline| limits = service.pipeline_limits(pipeline) } }

      expect(limits.value).to eq(%w[3 5])
    end
  end

  describe '#current_limit_from' do
    it 'does not read Redis' do
      expect(Gitlab::Redis::QueuesMetadata).not_to receive(:with)

      service.current_limit_from([nil, '5'])
    end

    it 'returns the worker default when neither limit is set' do
      expect(service.current_limit_from([nil, nil])).to eq(10)
    end

    it 'returns the adaptive limit' do
      expect(service.current_limit_from([nil, '5'])).to eq(5)
    end

    it 'prefers the override to the adaptive limit' do
      expect(service.current_limit_from(%w[3 5])).to eq(3)
    end

    it 'returns 0 for an undefined worker' do
      hide_const(worker_name)

      expect(service.current_limit_from(%w[3 5])).to eq(0)
    end

    it 'keeps a paused worker paused' do
      allow(worker_class).to receive(:get_concurrency_limit).and_return(-1)

      expect(service.current_limit_from(%w[3 5])).to eq(-1)
    end

    it 'returns 0 when execution tracking is disabled' do
      # get_concurrency_limit returns 0 when the global flag is off
      allow(worker_class).to receive(:get_concurrency_limit).and_return(0)
      stub_feature_flags(sidekiq_concurrency_limit_middleware: false)

      expect(service.current_limit_from(%w[3 5])).to eq(0)
    end

    it 'matches #current_limit for the values #pipeline_limits reads' do
      with_redis do |r|
        r.set(override_key, 3)
        r.set(key, 5)
      end
      limits = nil

      with_redis { |r| r.pipelined { |pipeline| limits = service.pipeline_limits(pipeline) } }

      expect(service.current_limit_from(limits.value)).to eq(service.current_limit)
    end
  end

  describe '#enqueue_limit' do
    let(:enqueue_limit) { Gitlab::SidekiqMiddleware::ConcurrencyLimit::EnqueueLimit }
    let(:redis) { instance_double(Redis) }

    before do
      allow(worker_class).to receive(:get_concurrency_limit).and_call_original
      # A Sidekiq process serving the worker's queue, so the local capacity settings are the worker's.
      allow(Gitlab::Runtime).to receive(:sidekiq?).and_return(true)
      allow(Sidekiq.default_configuration.default_capsule).to receive(:queues).and_return([worker_class.queue])
      stub_env('GITLAB_SIDEKIQ_MAX_REPLICAS', 0)
      stub_env('SIDEKIQ_CONCURRENCY', 0)
      allow(enqueue_limit).to receive(:read).with(worker_class).and_return(5)
      allow(enqueue_limit).to receive(:enabled_for?).with(worker_class).and_return(true)
      allow(Gitlab::Redis::QueuesMetadata).to receive(:with).and_yield(redis)
      allow(redis).to receive(:mget).with(override_key, key).and_return([nil, nil])
    end

    it 'uses the published default when the local process calculates zero', :aggregate_failures do
      expect(service.enqueue_limit).to eq(5)
      expect(service.current_limit).to eq(0)
    end

    it 'allows Sidekiq jobs without worker concurrency attributes' do
      stub_const(worker_name, Class.new)

      expect(service.enqueue_limit).to eq(0)
    end

    it 'falls back to the local default when the publication is missing' do
      allow(enqueue_limit).to receive(:read).with(worker_class).and_return(nil)
      stub_env('GITLAB_SIDEKIQ_MAX_REPLICAS', 10)
      stub_env('SIDEKIQ_CONCURRENCY', 10)
      worker_class.max_concurrency_limit_percentage 0.4

      expect(service.enqueue_limit).to eq(40)
    end

    it 'does not use another shard\'s capacity when the publication is missing', :aggregate_failures do
      allow(enqueue_limit).to receive(:read).with(worker_class).and_return(nil)
      allow(Sidekiq.default_configuration.default_capsule).to receive(:queues).and_return(['other_queue'])
      stub_env('GITLAB_SIDEKIQ_MAX_REPLICAS', 10)
      stub_env('SIDEKIQ_CONCURRENCY', 10)
      worker_class.max_concurrency_limit_percentage 0.4

      expect(service.enqueue_limit).to eq(0)
      expect(service.current_limit).to eq(40)
    end

    context 'on another shard' do
      before do
        stub_env('GITLAB_SIDEKIQ_MAX_REPLICAS', 10)
        stub_env('SIDEKIQ_CONCURRENCY', 10)
        worker_class.max_concurrency_limit_percentage 0.4
        allow(Sidekiq.default_configuration.default_capsule).to receive(:queues).and_return(['other_queue'])
      end

      [true, false].each do |enabled|
        context "with published defaults #{enabled ? 'enabled' : 'disabled'}" do
          before do
            allow(enqueue_limit).to receive(:enabled_for?).with(worker_class).and_return(enabled)
            allow(enqueue_limit).to receive(:read).with(worker_class).and_return(nil)
          end

          it 'keeps the adaptive limit' do
            allow(redis).to receive(:mget).and_return([nil, '7'])

            expect(service.enqueue_limit).to eq(7)
          end

          it 'prefers the override to the adaptive limit' do
            allow(redis).to receive(:mget).and_return(%w[3 7])

            expect(service.enqueue_limit).to eq(3)
          end

          it 'preserves an explicit pause' do
            worker_class.concurrency_limit -> { -1 }

            expect(service.enqueue_limit).to eq(-1)
          end

          it 'preserves an explicit limit' do
            worker_class.concurrency_limit -> { 6 }

            expect(service.enqueue_limit).to eq(6)
          end

          it 'fails open without using the other shard capacity when Redis fails' do
            allow(redis).to receive(:mget).and_raise(Redis::BaseError)
            allow(Gitlab::ErrorTracking).to receive(:track_exception)

            expect(service.enqueue_limit).to eq(0)
          end
        end
      end

      it 'does not read publications when the rollout is disabled' do
        allow(enqueue_limit).to receive(:enabled_for?).with(worker_class).and_return(false)
        expect(enqueue_limit).not_to receive(:read)

        expect(service.enqueue_limit).to eq(0)
      end

      it 'uses local capacity when a named capsule serves the worker queue' do
        allow(enqueue_limit).to receive(:read).with(worker_class).and_return(nil)
        capsule = instance_double(Sidekiq::Capsule, queues: [worker_class.queue])
        allow(Sidekiq.default_configuration).to receive(:capsules).and_return({ 'ci' => capsule })

        expect(service.enqueue_limit).to eq(40)
      end
    end

    it 'observes an override reset without waiting for the default cache', :aggregate_failures do
      allow(redis).to receive(:mget).and_return(['8', nil], [nil, nil])

      expect(service.enqueue_limit).to eq(8)
      expect(service.enqueue_limit).to eq(5)
    end

    it 'schedules an unresolved worker without looking up a published default' do
      hide_const(worker_name)
      expect(enqueue_limit).not_to receive(:read)

      expect(service.enqueue_limit).to eq(0)
    end

    context 'when Redis is unavailable' do
      let(:error) { Redis::BaseError.new('unavailable') }

      it 'falls back to the local default when the publication read raises' do
        allow(enqueue_limit).to receive(:read).with(worker_class).and_raise(error)
        expect(Gitlab::ErrorTracking).to receive(:track_exception).with(error, worker_class: worker_name)

        expect(service.enqueue_limit).to eq(0)
      end

      it 'falls back to the local default when live limits cannot be read' do
        allow(redis).to receive(:mget).and_raise(error)
        expect(Gitlab::ErrorTracking).to receive(:track_exception).with(error, worker_class: worker_name)

        expect(service.enqueue_limit).to eq(0)
      end

      it 'preserves a positive local default when live limits cannot be read' do
        stub_env('GITLAB_SIDEKIQ_MAX_REPLICAS', 10)
        stub_env('SIDEKIQ_CONCURRENCY', 10)
        worker_class.max_concurrency_limit_percentage 0.4
        allow(redis).to receive(:mget).and_raise(error)
        expect(Gitlab::ErrorTracking).to receive(:track_exception).with(error, worker_class: worker_name)

        expect(service.enqueue_limit).to eq(40)
      end

      it 'preserves an explicit limit when live limits cannot be read' do
        worker_class.concurrency_limit -> { 6 }
        allow(redis).to receive(:mget).and_raise(error)
        expect(Gitlab::ErrorTracking).to receive(:track_exception).with(error, worker_class: worker_name)

        expect(service.enqueue_limit).to eq(6)
      end

      it 'retries live limits on the next call after a failure', :aggregate_failures do
        allow(redis).to receive(:mget).and_raise(error)
        expect(Gitlab::ErrorTracking).to receive(:track_exception).with(error, worker_class: worker_name)
        expect(service.enqueue_limit).to eq(0)

        allow(redis).to receive(:mget).and_return(['8', nil])

        expect(service.enqueue_limit).to eq(8)
      end

      it 'does not swallow execution-time Redis errors' do
        allow(redis).to receive(:mget).and_raise(error)
        expect(Gitlab::ErrorTracking).not_to receive(:track_exception)

        expect { service.current_limit }.to raise_error(error)
      end
    end
  end

  describe '#set_current_limit!' do
    it 'sets the limit in Redis with an expiry', :aggregate_failures do
      service.set_current_limit!(15)

      expect(service.current_limit).to eq(15)
      with_redis { |r| expect(r.ttl(key)).to be_between(1, described_class::TTL.to_i) }
    end

    it 'rejects an adaptive write when an override was set after the initial check', :aggregate_failures do
      service.set_current_limit!(5)
      expect(service.override_active?).to be(false)
      service.set_override_limit!(30)

      expect(service.set_current_limit!(24)).to eq(0)
      expect(service.adaptive_limit).to eq(5)
      expect(service.current_limit).to eq(30)
    end
  end

  describe '#stored_adaptive_limit' do
    it 'returns nil when no adaptive value has been stored' do
      expect(service.stored_adaptive_limit).to be_nil
    end

    it 'returns the stored adaptive value' do
      with_redis { |r| r.set(key, 5, ex: described_class::TTL) }

      expect(service.stored_adaptive_limit).to eq(5)
    end
  end

  describe '#status' do
    let(:class_limit) { 10 }

    before do
      allow(worker_class).to receive(:configured_concurrency_limit).and_return(class_limit)
    end

    it 'reports the class limit as the default', :aggregate_failures do
      expect(service.status).to eq(
        effective_limit: 10,
        source: :default,
        class_limit: 10,
        adaptive_limit: nil,
        override_limit: nil,
        override_ttl: nil,
        default_limit_requires_shard_context: false,
        middleware_enabled: true,
        disabled_for_worker: false
      )
    end

    it 'reports the adaptive limit ahead of the default' do
      service.set_current_limit!(5)

      expect(service.status).to include(effective_limit: 5, source: :adaptive, adaptive_limit: 5)
    end

    it 'reports the override ahead of the adaptive limit', :aggregate_failures do
      service.set_current_limit!(5)
      service.set_override_limit!(20, ttl: 60)

      expect(service.status).to include(effective_limit: 20, source: :override, adaptive_limit: 5,
        override_limit: 20, override_ttl: be_between(1, 60))
    end

    it 'reports a paused worker ahead of an override' do
      service.set_override_limit!(20)
      allow(worker_class).to receive(:configured_concurrency_limit).and_return(-1)

      expect(service.status).to include(effective_limit: -1, source: :paused, class_limit: -1, override_limit: 20)
    end

    it 'reports no limit when the middleware flag is disabled', :aggregate_failures do
      service.set_override_limit!(20)
      stub_feature_flags(sidekiq_concurrency_limit_middleware: false)

      expect(service.status).to include(effective_limit: 0, source: :middleware_disabled, middleware_enabled: false,
        override_limit: 20)
    end

    it 'reports no limit when the worker bypass flag is enabled', :aggregate_failures do
      service.set_override_limit!(20)
      stub_feature_flags(disable_sidekiq_concurrency_limit_middleware_DummyWorker: true)

      expect(service.status).to include(effective_limit: 0, source: :worker_bypassed, disabled_for_worker: true,
        override_limit: 20)
    end

    it 'does not resolve the limit through the worker runtime default' do
      expect(worker_class).not_to receive(:get_concurrency_limit)

      service.status
    end

    context 'when the worker has no explicit limit' do
      let(:class_limit) { nil }

      it 'reports a shard-derived default as unknown rather than calculating it locally', :aggregate_failures do
        expect(worker_class).not_to receive(:calculate_default_limit_from_max_percentage)

        expect(service.status).to include(effective_limit: nil, source: :default, class_limit: nil,
          default_limit_requires_shard_context: true)
      end

      it 'reports an override ahead of an unknown default' do
        service.set_override_limit!(20)

        expect(service.status).to include(effective_limit: 20, source: :override,
          default_limit_requires_shard_context: true)
      end

      it 'reports a known unlimited default when shard-derived calculation is disabled' do
        stub_feature_flags(sidekiq_concurrency_limit_default_calculation: false)

        expect(service.status).to include(effective_limit: 0, source: :default, class_limit: nil,
          default_limit_requires_shard_context: false)
      end
    end

    it 'reports no limit for an undefined worker' do
      hide_const(worker_name)

      expect(service.status).to include(effective_limit: 0, source: :default, class_limit: 0,
        default_limit_requires_shard_context: false)
    end

    context 'with an explicit class limit' do
      before do
        allow(worker_class).to receive(:get_concurrency_limit).and_call_original
        worker_class.concurrency_limit -> { class_limit }
      end

      [[nil, nil], [nil, 5], [20, 5], [20, nil]].each do |override, adaptive|
        it "matches #current_limit with override #{override.inspect} and adaptive limit #{adaptive.inspect}" do
          service.set_current_limit!(adaptive) if adaptive
          service.set_override_limit!(override) if override

          expect(service.status[:effective_limit]).to eq(service.current_limit)
        end
      end
    end
  end

  describe '#adaptive_limit' do
    it 'falls back to the worker default when no adaptive value has been stored' do
      expect(service.adaptive_limit).to eq(10)
    end

    it 'returns the stored adaptive value' do
      with_redis { |r| r.set(key, 5, ex: described_class::TTL) }

      expect(service.adaptive_limit).to eq(5)
    end
  end

  describe '#set_override_limit!' do
    it 'rejects the worker responsible for draining deferred jobs' do
      manager = described_class.new(worker_name: 'ConcurrencyLimit::ResumeWorker', prefix: redis_key_prefix)

      expect { manager.set_override_limit!(1) }.to raise_error(described_class::InvalidOverrideError)
    end

    it 'rejects a worker name that is not the class name' do
      manager = described_class.new(worker_name: "::#{worker_name}", prefix: redis_key_prefix)

      expect { manager.set_override_limit!(20) }
        .to raise_error(described_class::InvalidOverrideError, "Use the class name #{worker_name}")
    end

    [1, 5, 30].each do |limit|
      it "enforces an override of #{limit}", :aggregate_failures do
        service.set_current_limit!(8)
        service.set_override_limit!(limit)

        expect(service.current_limit).to eq(limit)
        expect(service.adaptive_limit).to eq(8)
        expect(service.override_status).to include(limit: limit, ttl: be_between(1, 1800))
      end
    end

    [0, -1, 1.5, '10', nil].each do |limit|
      it "rejects invalid limit #{limit.inspect}" do
        expect { service.set_override_limit!(limit) }.to raise_error(described_class::InvalidOverrideError)
      end
    end

    [0, -1, 86401, 1.5, '60', nil].each do |ttl|
      it "rejects invalid TTL #{ttl.inspect}" do
        expect { service.set_override_limit!(20, ttl: ttl) }.to raise_error(described_class::InvalidOverrideError)
      end
    end

    it 'accepts a one-day override' do
      service.set_override_limit!(20, ttl: 86400)

      expect(service.override_status[:ttl]).to be_between(86398, 86400)
    end

    it 'temporarily limits an unlimited worker' do
      allow(worker_class).to receive(:get_concurrency_limit).and_return(0)
      service.set_override_limit!(5)

      expect(service.current_limit).to eq(5)
    end

    it 'rejects a paused worker' do
      allow(worker_class).to receive(:get_concurrency_limit).and_return(-1)

      expect { service.set_override_limit!(20) }
        .to raise_error(described_class::InvalidOverrideError, 'Worker is paused')
    end

    it 'rejects a paused worker even when the global flag masks its limit' do
      allow(worker_class).to receive_messages(get_concurrency_limit: 0, configured_concurrency_limit: -1)

      expect { service.set_override_limit!(20) }.to raise_error(described_class::InvalidOverrideError)
    end

    it 'rejects an override while the global flag is off' do
      stub_feature_flags(sidekiq_concurrency_limit_middleware: false)

      expect { service.set_override_limit!(20) }.to raise_error(
        described_class::InvalidOverrideError,
        'Concurrency limits are disabled by sidekiq_concurrency_limit_middleware'
      )
    end

    it 'rejects a worker whose limits are disabled by the per-worker flag' do
      stub_feature_flags(disable_sidekiq_concurrency_limit_middleware_DummyWorker: true)

      expect { service.set_override_limit!(20) }.to raise_error(
        described_class::InvalidOverrideError,
        'Concurrency limits are disabled for this worker by disable_sidekiq_concurrency_limit_middleware_DummyWorker'
      )
    end

    it 'names the maximum TTL in the rejection message' do
      expect { service.set_override_limit!(20, ttl: 86401) }
        .to raise_error(described_class::InvalidOverrideError, 'TTL must be an integer between 1 and 86400 seconds')
    end

    it 'logs the override' do
      expect(Sidekiq.logger).to receive(:info).with(
        a_hash_including(
          'class' => worker_name,
          'job_status' => 'concurrency_limit_override',
          'concurrency_limit_override_action' => 'set',
          'concurrency_limit_override' => 20,
          'concurrency_limit_override_ttl' => 60
        )
      )

      service.set_override_limit!(20, ttl: 60)
    end

    it 'preserves an existing override when replacement validation fails', :aggregate_failures do
      service.set_override_limit!(20)

      expect { service.set_override_limit!(0) }.to raise_error(described_class::InvalidOverrideError)
      expect(service.current_limit).to eq(20)
    end

    it 'replaces the limit and TTL', :aggregate_failures do
      service.set_override_limit!(20, ttl: 60)
      service.set_override_limit!(2, ttl: 3600)

      expect(service.current_limit).to eq(2)
      expect(service.override_status[:ttl]).to be_between(3598, 3600)
    end

    it 'rejects a non-worker class' do
      stub_const(worker_name, String)

      expect { service.set_override_limit!(20) }.to raise_error(described_class::InvalidOverrideError)
    end

    it 'rejects an unknown worker' do
      hide_const(worker_name)

      expect { service.set_override_limit!(20) }.to raise_error(described_class::InvalidOverrideError)
    end
  end

  describe 'override lifecycle' do
    before do
      service.set_current_limit!(5)
      service.set_override_limit!(20)
    end

    it 'restores the adaptive limit when cleared', :aggregate_failures do
      service.clear_override_limit!

      expect(service.current_limit).to eq(5)
      expect(service.override_active?).to be(false)
      expect(service.override_status).to eq(limit: nil, ttl: nil)
    end

    it 'logs the reset' do
      expect(Sidekiq.logger).to receive(:info).with(
        a_hash_including('class' => worker_name, 'concurrency_limit_override_action' => 'reset')
      )

      service.clear_override_limit!
    end

    it 'restores the adaptive limit when expired' do
      with_redis { |r| r.expire(override_key, 0) }

      expect(service.current_limit).to eq(5)
    end

    it 'restores the default if both values have expired' do
      with_redis { |r| r.del(override_key, key) }

      expect(service.current_limit).to eq(10)
    end

    it 'honours a subsequent pause even with a stored adaptive limit' do
      allow(worker_class).to receive(:get_concurrency_limit).and_return(-1)

      expect(service.current_limit).to eq(-1)
    end

    it 'does not enforce a limit when execution tracking is disabled' do
      # get_concurrency_limit returns 0 when the global flag is off
      allow(worker_class).to receive(:get_concurrency_limit).and_return(0)
      stub_feature_flags(sidekiq_concurrency_limit_middleware: false)

      expect(service.current_limit).to eq(0)
    end

    it 'does not check the global flag again when the worker default is already known' do
      expect(Feature).not_to receive(:enabled?).with(:sidekiq_concurrency_limit_middleware, anything, anything)

      expect(service.current_limit).to eq(20)
    end

    it 'does not use the override as input to adaptive throttling' do
      expect(service.adaptive_limit).to eq(5)
    end
  end

  def with_redis(&block)
    Gitlab::Redis::QueuesMetadata.with(&block)
  end
end
