# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::SidekiqMiddleware::Throttling::PoolSaturation, :clean_gitlab_redis_shared_state,
  feature_category: :scalability do
  let(:pool) { 'gitlabhq_production_sidekiq_urgent' }
  let(:other_pool) { 'gitlabhq_production_sidekiq' }
  let(:verdict_class) { Gitlab::SidekiqMiddleware::Throttling::PoolVerdict }
  let(:settings) do
    { pgbouncer_saturation_sli_query: { main: { pool => 'query', other_pool => 'other query' } } }
  end

  before do
    allow(Gitlab::Database::LoadBalancing).to receive(:base_models).and_return([ApplicationRecord])
    stub_application_setting(prometheus_alert_db_indicators_settings: settings)
  end

  describe '.leading_stopped_pools' do
    subject(:matches) { described_class.leading_stopped_pools('WorkerA') }

    it 'returns the stopped pool the worker leads' do
      verdict_class.write(:main, pool, verdict_class.new('stop', 'saturated', leaders: %w[WorkerA WorkerB]))
      verdict_class.write(:main, other_pool, verdict_class.new('stop', 'saturated', leaders: %w[WorkerB]))

      expect(matches.size).to eq(1)
      expect(matches.first).to have_attributes(connection_name: :main, pool: pool)
      expect(matches.first.verdict.leaders).to eq(%w[WorkerA WorkerB])
    end

    it 'returns every stopped pool the worker leads' do
      verdict_class.write(:main, pool, verdict_class.new('stop', 'saturated', leaders: %w[WorkerA]))
      verdict_class.write(:main, other_pool, verdict_class.new('stop', 'saturated', leaders: %w[WorkerA]))

      expect(matches.map(&:pool)).to contain_exactly(pool, other_pool)
    end

    it 'ignores a pool the worker leads that is not stopped' do
      verdict_class.write(:main, pool, verdict_class.new('normal', 'healthy', leaders: %w[WorkerA]))

      expect(matches).to be_empty
    end

    it 'ignores a stopped pool without a verdict for this worker' do
      verdict_class.write(:main, pool, verdict_class.new('stop', 'saturated'))

      expect(matches).to be_empty
    end

    context 'when the evaluator feature flag is disabled' do
      before do
        stub_feature_flags(sidekiq_throttling_pgbouncer_evaluator: false)
      end

      it 'ignores a stored stop the worker leads, without reading verdicts' do
        verdict_class.write(:main, pool, verdict_class.new('stop', 'saturated', leaders: %w[WorkerA]))

        expect(Gitlab::Redis::SharedState).not_to receive(:with)

        expect(matches).to be_empty
      end
    end

    context 'when no pool is configured' do
      let(:settings) { {} }

      it 'returns nothing without reading verdicts' do
        expect(Gitlab::Redis::SharedState).not_to receive(:with)

        expect(matches).to be_empty
      end
    end
  end
end
