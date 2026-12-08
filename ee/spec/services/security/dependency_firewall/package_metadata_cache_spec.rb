# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::DependencyFirewall::PackageMetadataCache, :clean_gitlab_redis_cache,
  feature_category: :dependency_firewall do
  let(:attributes) { { root_namespace_id: 1, purl_type: 'npm', name: 'lodash', version: '4.17.21' } }

  let(:metadata) do
    described_class::Entry.new(
      license_names: ['MIT'],
      vulnerabilities: [{ id: 'CVE-2021-1', severity: 'high' }],
      malicious_packages: [{ advisory_xid: 'mal-1' }]
    )
  end

  let(:empty) { described_class::Entry.new(license_names: [], vulnerabilities: [], malicious_packages: []) }

  subject(:cache) { described_class.new(**attributes) }

  def redis_key
    Gitlab::Redis::Cache.with { |redis| redis.scan_each(match: 'dependency_firewall:package_metadata:*').first }
  end

  def ttl
    Gitlab::Redis::Cache.with { |redis| redis.ttl(redis_key) }
  end

  describe '#read' do
    it 'returns nil when nothing is cached' do
      expect(cache.read).to be_nil
    end

    it 'returns what was written' do
      cache.write(metadata)

      expect(cache.read).to have_attributes(metadata.to_h.except(:expires_at))
    end

    it 'caches a clean package' do
      cache.write(empty)

      expect(cache.read).to have_attributes(empty.to_h.except(:expires_at))
    end

    it 'reports how long the cached copy has left' do
      cache.write(metadata)
      Gitlab::Redis::Cache.with { |redis| redis.pexpire(redis_key, 90_000) }

      expect(cache.read.expires_at).to be_within(1.second).of(90.seconds.from_now)
    end

    it 'reports the cached copy as expired when it has no expiry' do
      cache.write(metadata)
      Gitlab::Redis::Cache.with { |redis| redis.persist(redis_key) }

      expect(cache.read.expires_at).to be_within(1.second).of(Time.current)
    end

    it 'does not extend the TTL' do
      cache.write(metadata)
      Gitlab::Redis::Cache.with { |redis| redis.expire(redis_key, 10) }

      cache.read

      expect(ttl).to be_between(1, 10)
    end

    where(:attribute, :value) do
      [
        [:purl_type, 'pypi'],
        [:name, 'underscore'],
        [:version, '4.17.20']
      ]
    end

    with_them do
      it 'does not return metadata for a different package' do
        cache.write(metadata)

        expect(described_class.new(**attributes, attribute => value).read).to be_nil
      end
    end

    it 'does not return metadata written for another top-level namespace' do
      cache.write(metadata)

      expect(described_class.new(**attributes, root_namespace_id: 2).read).to be_nil
    end

    it 'uses the same key for a nil and an empty version' do
      described_class.new(**attributes, version: nil).write(metadata)

      expect(described_class.new(**attributes, version: '').read)
        .to have_attributes(metadata.to_h.except(:expires_at))
    end

    where(:stored_value) { ['not json', '1', '[1,2]', '{"a":1}'] }

    with_them do
      it 'treats an unreadable entry as a miss', :aggregate_failures do
        cache.write(metadata)
        Gitlab::Redis::Cache.with { |redis| redis.set(redis_key, stored_value) }

        expect(Gitlab::ErrorTracking).to receive(:track_exception).with(anything, purl_type: 'npm')
        expect(cache.read).to be_nil
      end
    end

    context 'when Redis is unavailable' do
      where(:error) { [Redis::CannotConnectError, RedisClient::ConnectionError, ConnectionPool::TimeoutError] }

      with_them do
        before do
          allow(Gitlab::Redis::Cache).to receive(:with).and_raise(error)
        end

        it 'tracks the error and returns nil', :aggregate_failures do
          expect(Gitlab::ErrorTracking).to receive(:track_exception).with(instance_of(error), purl_type: 'npm')

          expect(cache.read).to be_nil
        end
      end
    end
  end

  describe '#write' do
    it 'returns the expiry the cached copy was given' do
      expect(cache.write(metadata)).to be_within(1.second).of(described_class::TTL.from_now)
    end

    it 'sets the TTL' do
      cache.write(metadata)

      expect(ttl).to be_within(5).of(described_class::TTL.to_i)
    end

    context 'when Redis is unavailable' do
      where(:error) { [Redis::CannotConnectError, RedisClient::ConnectionError, ConnectionPool::TimeoutError] }

      with_them do
        before do
          allow(Gitlab::Redis::Cache).to receive(:with).and_raise(error)
        end

        it 'tracks the error without raising', :aggregate_failures do
          expect(Gitlab::ErrorTracking).to receive(:track_exception).with(instance_of(error), purl_type: 'npm')

          expect { cache.write(metadata) }.not_to raise_error
        end
      end
    end
  end
end
