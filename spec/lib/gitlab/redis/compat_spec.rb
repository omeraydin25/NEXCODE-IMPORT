# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Redis::Compat, :clean_gitlab_redis_shared_state, feature_category: :redis do
  using RSpec::Parameterized::TableSyntax

  let(:key) { 'gitlab:redis:compat:spec' }

  def with_redis(&block)
    Gitlab::Redis::SharedState.with(&block)
  end

  def ttl
    with_redis { |redis| redis.ttl(key) }
  end

  describe '.nx' do
    it 'sets the TTL on a key with no expiry' do
      with_redis { |redis| redis.set(key, 1) }

      expect(with_redis { |redis| described_class.nx(redis, key, 100) }).to eq(1)
      expect(ttl).to be_within(1).of(100)
    end

    it 'does not change the TTL of a key with an expiry' do
      with_redis { |redis| redis.set(key, 1, ex: 50) }

      expect(with_redis { |redis| described_class.nx(redis, key, 100) }).to eq(0)
      expect(ttl).to be_within(1).of(50)
    end

    it 'does nothing for a missing key' do
      expect(with_redis { |redis| described_class.nx(redis, key, 100) }).to eq(0)
      expect(ttl).to eq(-2)
    end

    it 'works inside a transaction' do
      with_redis do |redis|
        redis.multi do |transaction|
          transaction.sadd(key, 'a')
          described_class.nx(transaction, key, 100)
        end
      end

      expect(ttl).to be_within(1).of(100)
    end
  end

  describe '.nx_or_gt' do
    where(:existing_ttl, :new_ttl, :result, :expected_ttl) do
      nil | 100 | 1 | 100
      50  | 100 | 1 | 100
      150 | 100 | 0 | 150
    end

    with_them do
      it 'sets or extends the TTL, but never shortens it', :aggregate_failures do
        with_redis { |redis| redis.set(key, 1, ex: existing_ttl) }

        expect(with_redis { |redis| described_class.nx_or_gt(redis, key, new_ttl) }).to eq(result)
        expect(ttl).to be_within(1).of(expected_ttl)
      end
    end

    it 'extends a TTL that is less than a second shorter' do
      with_redis { |redis| redis.set(key, 1, px: 99_600) }

      expect(with_redis { |redis| described_class.nx_or_gt(redis, key, 100) }).to eq(1)
      expect(with_redis { |redis| redis.pttl(key) }).to be > 99_600
    end

    it 'works inside a transaction' do
      with_redis do |redis|
        redis.multi do |transaction|
          transaction.hset(key, 'a', 1)
          described_class.nx_or_gt(transaction, key, 100)
          described_class.nx_or_gt(transaction, key, 50)
        end
      end

      expect(ttl).to be_within(1).of(100)
    end
  end

  describe '.zadd_gt' do
    where(:existing_score, :new_score, :result, :expected_score) do
      nil | 10 | 1 | 10.0
      5   | 10 | 0 | 10.0
      10  | 10 | 0 | 10.0
      15  | 10 | 0 | 15.0
    end

    with_them do
      it 'adds the member or raises its score, but never lowers it', :aggregate_failures do
        with_redis { |redis| redis.zadd(key, existing_score, 'a') } if existing_score

        expect(with_redis { |redis| described_class.zadd_gt(redis, key, new_score, 'a') }).to eq(result)
        expect(with_redis { |redis| redis.zscore(key, 'a') }).to eq(expected_score)
      end
    end

    it 'works inside a pipeline' do
      with_redis do |redis|
        redis.pipelined do |pipeline|
          described_class.zadd_gt(pipeline, key, 20, 1)
          described_class.zadd_gt(pipeline, key, 10, 1)
        end
      end

      expect(with_redis { |redis| redis.zscore(key, 1) }).to eq(20.0)
    end
  end

  describe '.set_get' do
    it 'sets the value and TTL, and returns the previous value', :aggregate_failures do
      with_redis { |redis| redis.set(key, 'old') }

      expect(with_redis { |redis| described_class.set_get(redis, key, 'new', 100) }).to eq('old')
      expect(with_redis { |redis| redis.get(key) }).to eq('new')
      expect(ttl).to be_within(1).of(100)
    end

    it 'returns nil for a missing key' do
      expect(with_redis { |redis| described_class.set_get(redis, key, 'new', 100) }).to be_nil
      expect(ttl).to be_within(1).of(100)
    end

    it 'replaces a shorter TTL' do
      with_redis { |redis| redis.set(key, 'old', ex: 10) }

      with_redis { |redis| described_class.set_get(redis, key, 'new', 100) }

      expect(ttl).to be_within(1).of(100)
    end

    it 'works inside a transaction', :aggregate_failures do
      with_redis { |redis| redis.set(key, 'old') }

      result = with_redis do |redis|
        redis.multi { |transaction| described_class.set_get(transaction, key, 'new', 100) }
      end

      expect(result).to eq(['old'])
      expect(with_redis { |redis| redis.get(key) }).to eq('new')
      expect(ttl).to be_within(1).of(100)
    end
  end

  describe '.zmscore' do
    it 'returns the score of each member, and nil for a missing one' do
      with_redis { |redis| redis.zadd(key, [[1, 'a'], [2.5, 'b'], ['+inf', 'c']]) }

      expect(with_redis { |redis| described_class.zmscore(redis, key, %w[a missing b c]) })
        .to eq([1.0, nil, 2.5, Float::INFINITY])
    end

    it 'returns nils for a missing key' do
      expect(with_redis { |redis| described_class.zmscore(redis, key, [1, 2]) }).to eq([nil, nil])
    end
  end
end
