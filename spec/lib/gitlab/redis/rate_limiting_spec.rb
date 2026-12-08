# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Redis::RateLimiting do
  include_examples "redis_new_instance_shared_examples", 'rate_limiting', Gitlab::Redis::Cache

  describe '.log_if_using_cache_config' do
    include TmpdirHelper

    subject(:log_if_using_cache_config) { described_class.log_if_using_cache_config }

    let(:rails_root) { mktmpdir }
    let(:redis_yml) { { 'cache' => 'redis://cache:6379' } }

    # Both stores read a real redis.yml, so the spec sees whatever shape params really has.
    before do
      FileUtils.mkdir_p(File.join(rails_root, 'config'))
      File.write(File.join(rails_root, 'config/redis.yml'), { 'test' => redis_yml }.to_json)

      [described_class, Gitlab::Redis::Cache].each do |klass|
        allow(klass).to receive(:config_file_name).and_call_original
        allow(klass).to receive(:rails_root).and_return(rails_root)
        clear_cached_params(klass)
      end

      allow(Gitlab::AppLogger).to receive(:info)
    end

    after do
      [described_class, Gitlab::Redis::Cache].each { |klass| clear_cached_params(klass) }
    end

    def clear_cached_params(klass)
      klass.remove_instance_variable(:@params) if klass.instance_variable_defined?(:@params)
    end

    context 'when it falls back to the Cache config' do
      it 'logs that it uses the Cache config' do
        log_if_using_cache_config

        expect(Gitlab::AppLogger).to have_received(:info).with(
          message: 'Rate limiting Redis uses the same config as Cache',
          store: 'RateLimiting',
          fallback_store: 'Cache'
        )
      end
    end

    context 'when it has its own config' do
      let(:redis_yml) { super().merge('rate_limiting' => 'redis://rate-limiting:6379') }

      it 'logs nothing' do
        log_if_using_cache_config

        expect(Gitlab::AppLogger).not_to have_received(:info)
      end
    end

    context 'when only resque.yml has an entry' do
      let(:redis_yml) { {} }

      before do
        File.write(File.join(rails_root, 'config/resque.yml'), { 'test' => 'redis://resque:6379' }.to_json)
      end

      it 'logs that it uses the Cache config' do
        log_if_using_cache_config

        expect(Gitlab::AppLogger).to have_received(:info).with(
          message: 'Rate limiting Redis uses the same config as Cache',
          store: 'RateLimiting',
          fallback_store: 'Cache'
        )
      end
    end
  end

  describe '.init_redis' do
    let(:expected_defaults) do
      {
        connect_timeout: 0.5,
        read_timeout: 1,
        write_timeout: 1,
        reconnect_attempts: 0,
        circuit_breaker: {
          error_threshold: 8,
          error_threshold_timeout: 10,
          error_timeout: 10,
          success_threshold: 2
        }
      }
    end

    context 'when using Redis' do
      let(:config) { { url: 'redis://127.0.0.0:0' } }
      let(:expected_options) do
        expected_defaults.deep_merge(reconnect_attempts: 1, circuit_breaker: { error_threshold: 4 })
      end

      it 'applies the fail-fast client options' do
        expect(::Redis).to receive(:new).with(hash_including(expected_options))

        described_class.send(:init_redis, config)
      end

      it 'keeps the rest of the config' do
        expect(::Redis).to receive(:new).with(hash_including(config))

        described_class.send(:init_redis, config)
      end

      it 'lets explicit config override the defaults' do
        expect(::Redis).to receive(:new)
          .with(hash_including(expected_options.merge(read_timeout: 2, reconnect_attempts: 2)))

        described_class.send(:init_redis, config.merge(read_timeout: 2, reconnect_attempts: 2))
      end

      it 'keeps the other circuit breaker defaults when only part of circuit_breaker is overridden' do
        expect(::Redis).to receive(:new).with(
          hash_including(
            circuit_breaker: expected_options[:circuit_breaker].merge(error_threshold: 3)
          )
        )

        described_class.send(:init_redis, config.merge(circuit_breaker: { error_threshold: 3 }))
      end
    end

    context 'when using RedisCluster' do
      let(:config) { { nodes: [{ host: '127.0.0.0', port: 0 }] } }

      it 'applies the fail-fast client options' do
        expect(::Redis::Cluster).to receive(:new).with(hash_including(expected_defaults))

        described_class.send(:init_redis, config)
      end

      it 'keeps the rest of the config' do
        expect(::Redis::Cluster).to receive(:new).with(hash_including(config))

        described_class.send(:init_redis, config)
      end

      it 'lets explicit config override the defaults' do
        expect(::Redis::Cluster).to receive(:new)
          .with(hash_including(expected_defaults.merge(read_timeout: 2)))

        described_class.send(:init_redis, config.merge(read_timeout: 2))
      end

      it 'keeps the other circuit breaker defaults when only part of circuit_breaker is overridden' do
        expect(::Redis::Cluster).to receive(:new).with(
          hash_including(
            circuit_breaker: expected_defaults[:circuit_breaker].merge(error_threshold: 3)
          )
        )

        described_class.send(:init_redis, config.merge(circuit_breaker: { error_threshold: 3 }))
      end
    end
  end

  describe 'circuit breaker' do
    # A real (non-cluster) client from .init_redis with its default options, pointed at an address that cannot be
    # connected to. Each .ping makes 2 connect attempts (the call and its one reconnect), and the breaker counts each
    # failed attempt as a connection error. With the non-cluster error_threshold of 4, two failed pings open it.
    let(:client) { described_class.send(:init_redis, { url: 'redis://127.0.0.0:0' }) }

    it 'keeps trying to connect while below the error threshold' do
      # First ping: 2 failed connect attempts, so 2 of the 4 allowed errors. The breaker is still closed.
      expect { client.ping }.to raise_error(::Redis::CannotConnectError) do |error|
        expect(error.message).not_to include('Too many connection errors')
      end
    end

    it 'opens after error_threshold connection errors and then fails fast' do
      # Two failed pings are 4 failed connect attempts, which reaches the threshold of 4 and opens the breaker.
      # Both are real connection failures, not rejections by the breaker.
      2.times do
        expect { client.ping }.to raise_error(::Redis::CannotConnectError) do |error|
          expect(error.message).not_to include('Too many connection errors')
        end
      end

      # The next ping is rejected by the open breaker. It never tries to connect.
      expect { client.ping }.to raise_error(::Redis::CannotConnectError, /Too many connection errors/)
    end
  end

  describe '.params' do
    # The timeouts are applied in .init_redis, not in .params. Adding them to params would make them differ from
    # Cache's params, and .log_if_using_cache_config would no longer detect the fallback.
    it 'does not include the fail-fast client options' do
      expect(described_class.params.keys).not_to include(:connect_timeout, :read_timeout, :write_timeout,
        :reconnect_attempts)
    end
  end

  describe '.with_suppressed_errors' do
    subject(:ping) { described_class.with_suppressed_errors(&:ping) }

    before do
      allow(described_class).to receive(:with).and_yield(redis)
    end

    context 'when using Redis' do
      let(:redis) { described_class.send(:init_redis, { url: 'redis://127.0.0.0:0' }) }

      it 'tracks the error and returns nil' do
        expect(Gitlab::ErrorTracking).to receive(:track_and_raise_for_dev_exception)
          .with(a_kind_of(::Redis::CannotConnectError))

        expect(ping).to be_nil
      end
    end

    context 'when using RedisCluster' do
      let(:redis) do
        described_class.send(:init_redis, {
          nodes: [
            { host: '127.0.0.0', port: 0, db: 1 },
            { host: '127.0.0.0', port: 0, db: 2 },
            { host: '127.0.0.0', port: 0, db: 3 }
          ]
        })
      end

      it 'tracks the error and returns nil' do
        expect(Gitlab::ErrorTracking).to receive(:track_and_raise_for_dev_exception)
          .with(a_kind_of(::Redis::Cluster::InitialSetupError))

        expect(ping).to be_nil
      end
    end

    context 'with a RedisClient exception' do
      let(:redis) { instance_double(Redis) }

      before do
        allow(redis).to receive(:ping).and_raise(::RedisClient::ReadTimeoutError)
      end

      it 'tracks the error and returns nil' do
        expect(Gitlab::ErrorTracking).to receive(:track_and_raise_for_dev_exception)
          .with(a_kind_of(::RedisClient::ReadTimeoutError))

        expect(ping).to be_nil
      end
    end
  end
end
