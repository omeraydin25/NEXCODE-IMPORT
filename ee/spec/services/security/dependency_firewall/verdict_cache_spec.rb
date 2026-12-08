# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::DependencyFirewall::VerdictCache, :clean_gitlab_redis_cache,
  feature_category: :dependency_firewall do
  let(:attributes) do
    { project_id: 1, operation: 1, pkg_type: 'npm', name: 'lodash', version: '4.17.21', policy_state: ['abc', false] }
  end

  let(:blocked) do
    described_class::Entry.new(status: :blocked, tracked: true, rule_type: 'malicious', rule_id: 7,
      message: "Package 'lodash' violates 'Block' policy",
      audit_message: 'Blocked package download for dependency pkg:npm/lodash@4.17.21 due to Block violation',
      audit_details: { 'purl' => 'pkg:npm/lodash@4.17.21' })
  end

  let(:allowed) { described_class::Entry.new(status: :allowed, tracked: false) }

  subject(:cache) { described_class.new(**attributes) }

  def keys
    Gitlab::Redis::Cache.with { |redis| redis.scan_each(match: 'dependency_firewall:verdicts:*').to_a }
  end

  def pttl
    Gitlab::Redis::Cache.with { |redis| redis.pttl(keys.first) }
  end

  describe '#read' do
    it 'returns nil when nothing is cached' do
      expect(cache.read).to be_nil
    end

    it 'returns what was written' do
      cache.write(blocked, expires_in: 60)

      expect(cache.read).to eq(blocked)
    end

    it 'returns the audit event of the evaluation, with string keys after the round trip' do
      cache.write(blocked.dup.tap { |entry| entry.audit_details = { purl: 'pkg:npm/lodash@4.17.21' } },
        expires_in: 60)

      expect(cache.read).to have_attributes(audit_message: blocked.audit_message,
        audit_details: { 'purl' => 'pkg:npm/lodash@4.17.21' })
    end

    it 'does not extend the expiry' do
      cache.write(allowed, expires_in: 10)

      cache.read

      expect(pttl).to be_between(1, 10_000)
    end

    where(:attribute, :value) do
      [
        [:project_id, 2],
        [:operation, 2],
        [:pkg_type, 'pypi'],
        [:name, 'underscore'],
        [:version, '4.17.20'],
        [:policy_state, ['def', false]],
        [:policy_state, ['abc', true]]
      ]
    end

    with_them do
      it 'does not return a verdict cached for a different coordinate' do
        cache.write(allowed, expires_in: 60)

        expect(described_class.new(**attributes, attribute => value).read).to be_nil
      end
    end

    it 'uses the same key for a nil and an empty version' do
      described_class.new(**attributes, version: nil).write(allowed, expires_in: 60)

      expect(described_class.new(**attributes, version: '').read).to eq(allowed)
    end

    where(:stored_value) do
      ['["x",1]', 'not json', '1', '{"a":1}', '["a",1]', '["a",1,null,null,null,1,{}]', '["a",1,null,null,null,"m",1]']
    end

    with_them do
      it 'treats an unreadable entry as a miss', :aggregate_failures do
        cache.write(allowed, expires_in: 60)
        Gitlab::Redis::Cache.with { |redis| redis.set(keys.first, stored_value) }

        expect(Gitlab::ErrorTracking).to receive(:track_exception).with(anything, project_id: 1)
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
          expect(Gitlab::ErrorTracking).to receive(:track_exception).with(instance_of(error), project_id: 1)

          expect(cache.read).to be_nil
        end
      end
    end
  end

  describe '#write' do
    it 'stores each verdict under its own key, scoped to the project', :aggregate_failures do
      cache.write(allowed, expires_in: 60)
      described_class.new(**attributes, name: 'underscore').write(blocked, expires_in: 60)

      expect(keys.size).to eq(2)
      expect(keys).to all(start_with('dependency_firewall:verdicts:v1:1:'))
    end

    it 'expires the entry after the given time' do
      cache.write(allowed, expires_in: 90.5)

      expect(pttl).to be_between(89_000, 90_500)
    end

    it 'writes nothing when less than a millisecond is left', :aggregate_failures do
      cache.write(allowed, expires_in: 0.0001)
      cache.write(allowed, expires_in: 0)

      expect(keys).to be_empty
    end

    it 'keeps a verdict with no audit event compact' do
      cache.write(allowed, expires_in: 60)

      expect(Gitlab::Redis::Cache.with { |redis| redis.get(keys.first) }).to eq('["a",0]')
    end

    context 'when Redis is unavailable' do
      before do
        allow(Gitlab::Redis::Cache).to receive(:with).and_raise(Redis::CannotConnectError)
      end

      it 'tracks the error without raising', :aggregate_failures do
        expect(Gitlab::ErrorTracking).to receive(:track_exception)
          .with(instance_of(Redis::CannotConnectError), project_id: 1)

        expect { cache.write(allowed, expires_in: 60) }.not_to raise_error
      end
    end
  end
end
