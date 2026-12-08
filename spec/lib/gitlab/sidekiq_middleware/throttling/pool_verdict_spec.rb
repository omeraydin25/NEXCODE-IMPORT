# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::SidekiqMiddleware::Throttling::PoolVerdict, :clean_gitlab_redis_shared_state,
  feature_category: :scalability do
  using RSpec::Parameterized::TableSyntax

  let(:pool) { 'gitlabhq_production_sidekiq_urgent' }
  let(:key) { "gitlab:sidekiq_throttling:pool_verdict:main:#{pool}" }

  describe '.from_signal' do
    where(:signal_class, :status, :gauge_value) do
      Gitlab::Database::HealthStatus::Signals::Stop         | 'stop'      | 1
      Gitlab::Database::HealthStatus::Signals::Normal       | 'normal'    | 0
      Gitlab::Database::HealthStatus::Signals::Unknown      | 'no_signal' | -1
      Gitlab::Database::HealthStatus::Signals::NotAvailable | 'no_signal' | -1
    end

    with_them do
      it 'maps the signal to a verdict' do
        verdict = described_class.from_signal(signal_class.new(described_class, reason: 'a reason'))

        expect(verdict.status).to eq(status)
        expect(verdict.reason).to eq('a reason')
        expect(verdict.gauge_value).to eq(gauge_value)
        expect(verdict.stop?).to eq(status == 'stop')
      end
    end
  end

  describe '#in_stop?' do
    where(:status, :stopped_at, :in_stop) do
      'stop'      | nil           | true
      'stop'      | 1_700_000_000 | true
      'no_signal' | 1_700_000_000 | true
      'no_signal' | nil           | false
      'normal'    | nil           | false
    end

    with_them do
      it { expect(described_class.new(status, 'a reason', stopped_at: stopped_at).in_stop?).to eq(in_stop) }
    end
  end

  describe '#carries_stop?' do
    where(:status, :stopped_at, :carries) do
      'no_signal' | 1_700_000_000 | true
      'no_signal' | nil           | false
      'stop'      | 1_700_000_000 | false
      'normal'    | nil           | false
    end

    with_them do
      it { expect(described_class.new(status, 'a reason', stopped_at: stopped_at).carries_stop?).to eq(carries) }
    end
  end

  describe '#without_stop_confirmed_before' do
    let(:cutoff) { 1_700_000_300 }

    def carrying(confirmed_at)
      described_class.new('no_signal', 'gap', stopped_at: 1_700_000_000, stop_confirmed_at: confirmed_at)
    end

    it 'keeps a stop confirmed at or after the cut-off' do
      expect(carrying(cutoff).without_stop_confirmed_before(cutoff)).to have_attributes(stopped_at: 1_700_000_000)
    end

    it 'drops a stop confirmed before the cut-off, keeping the reason' do
      expect(carrying(cutoff - 1).without_stop_confirmed_before(cutoff)).to have_attributes(
        status: 'no_signal', reason: 'gap', stopped_at: nil, stop_confirmed_at: nil, in_stop?: false)
    end

    it 'drops a carried stop with no confirmation time' do
      expect(carrying(nil).without_stop_confirmed_before(cutoff).stopped_at).to be_nil
    end

    it 'leaves stop and normal verdicts alone' do
      stop = described_class.new('stop', 'saturated', stopped_at: 1_700_000_000, stop_confirmed_at: 1)
      normal = described_class.new('normal', 'healthy')

      expect(stop.without_stop_confirmed_before(cutoff)).to be(stop)
      expect(normal.without_stop_confirmed_before(cutoff)).to be(normal)
    end
  end

  describe '.write and .read' do
    it 'stores the verdict with a TTL' do
      described_class.write(:main, pool, described_class.new('stop', 'saturated'))

      verdict = described_class.read(:main, pool)

      expect(verdict.status).to eq('stop')
      expect(verdict.reason).to eq('saturated')
      Gitlab::Redis::SharedState.with { |redis| expect(redis.ttl(key)).to be_within(1).of(90) }
    end

    it 'stores the verdict for the TTL it is given' do
      described_class.write(:main, pool, described_class.new('stop', 'saturated'), ttl: 180)

      Gitlab::Redis::SharedState.with { |redis| expect(redis.ttl(key)).to be_within(1).of(180) }
    end

    it 'keeps pools and databases apart' do
      described_class.write(:main, pool, described_class.new('stop', 'saturated'))

      expect(described_class.read(:ci, pool).status).to eq('no_signal')
      expect(described_class.read(:main, 'gitlabhq_production_sidekiq').status).to eq('no_signal')
    end

    it 'reads a missing key as no signal' do
      expect(described_class.read(:main, pool)).to have_attributes(status: 'no_signal', stop?: false)
    end

    where(:raw) do
      ['not json', '[1]', '{"status":"panic"}', '{}']
    end

    with_them do
      it 'reads an unexpected value as no signal' do
        Gitlab::Redis::SharedState.with { |redis| redis.set(key, raw) }

        expect(described_class.read(:main, pool).status).to eq('no_signal')
      end
    end

    it 'stores the leaders and the time the stop began' do
      described_class.write(:main, pool, described_class.new('stop', 'saturated',
        leaders: %w[WorkerA WorkerB], leaders_last_sample: %w[WorkerB], stopped_at: 1_700_000_000))

      expect(described_class.read(:main, pool)).to have_attributes(
        leaders: %w[WorkerA WorkerB], leaders_last_sample: %w[WorkerB], stopped_at: 1_700_000_000)
    end

    it 'reads a verdict written without leaders, as by an older evaluator' do
      Gitlab::Redis::SharedState.with { |redis| redis.set(key, '{"status":"stop","reason":"saturated"}') }

      expect(described_class.read(:main, pool)).to have_attributes(
        status: 'stop', leaders: [], leaders_last_sample: [], stopped_at: nil)
    end

    it 'carries the start and the last confirmation of an interrupted stop in a no signal verdict' do
      stop = described_class.new('stop', 'saturated', stopped_at: 1_700_000_000, stop_confirmed_at: 1_700_000_300)
      described_class.write(:main, pool, described_class.no_signal('gap', interrupted: stop))

      expect(described_class.read(:main, pool)).to have_attributes(
        status: 'no_signal', reason: 'gap', stopped_at: 1_700_000_000, stop_confirmed_at: 1_700_000_300)
    end

    it 'drops leader and time values of the wrong type' do
      Gitlab::Redis::SharedState.with do |redis|
        redis.set(key, '{"status":"stop","reason":"r","leaders":"WorkerA","leaders_last_sample":[1,"WorkerB"],' \
          '"stopped_at":"soon","stop_confirmed_at":"now"}')
      end

      expect(described_class.read(:main, pool)).to have_attributes(
        status: 'stop', leaders: [], leaders_last_sample: %w[WorkerB], stopped_at: nil, stop_confirmed_at: nil)
    end
  end

  describe '.read_many' do
    let(:other_pool) { 'gitlabhq_production_sidekiq' }

    it 'reads every pool, with a missing one as no signal' do
      described_class.write(:main, pool, described_class.new('stop', 'saturated'))

      verdicts = described_class.read_many(:main, [pool, other_pool])

      expect(verdicts.keys).to contain_exactly(pool, other_pool)
      expect(verdicts[pool].status).to eq('stop')
      expect(verdicts[other_pool].status).to eq('no_signal')
    end

    it 'does not call Redis without pools' do
      expect(Gitlab::Redis::SharedState).not_to receive(:with)

      expect(described_class.read_many(:main, [])).to eq({})
    end
  end
end
