# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Analytics::CycleAnalytics::RuntimeBudget, feature_category: :value_stream_management do
  before do
    stub_feature_flags(vsa_reduced_cron_limits: false)
  end

  let(:worker_class) do
    Class.new do
      include Analytics::CycleAnalytics::RuntimeBudget

      const_set(:MAX_RUNTIME, 200.seconds)

      public :max_runtime, :aggregation_runtime_limiter
    end
  end

  subject(:worker) { worker_class.new }

  describe '#max_runtime' do
    it 'uses the worker runtime' do
      expect(worker.max_runtime).to eq(200.seconds)
    end

    it 'shrinks the runtime when the vsa_reduced_cron_limits flag is enabled' do
      stub_feature_flags(vsa_reduced_cron_limits: true)

      expect(worker.max_runtime).to eq(50.seconds)
    end
  end

  describe '#aggregation_runtime_limiter' do
    let(:runtime_limiter) { Gitlab::Metrics::RuntimeLimiter.new(200.seconds) }

    it 'gives the aggregation its own budget' do
      expect(worker.aggregation_runtime_limiter(runtime_limiter).max_runtime).to eq(60.seconds)
    end

    it 'never exceeds the time left in the run' do
      allow(runtime_limiter).to receive(:elapsed_time).and_return(180)

      expect(worker.aggregation_runtime_limiter(runtime_limiter).max_runtime).to eq(20)
    end

    it 'shrinks the budget when the vsa_reduced_cron_limits flag is enabled' do
      stub_feature_flags(vsa_reduced_cron_limits: true)

      expect(worker.aggregation_runtime_limiter(runtime_limiter).max_runtime).to eq(15.seconds)
    end

    context 'when the vsa_per_aggregation_runtime_budget flag is disabled' do
      before do
        stub_feature_flags(vsa_per_aggregation_runtime_budget: false)
      end

      it 'gives the aggregation the whole run' do
        expect(worker.aggregation_runtime_limiter(runtime_limiter)).to equal(runtime_limiter)
      end

      it 'does not shrink the run when the vsa_reduced_cron_limits flag is enabled' do
        stub_feature_flags(vsa_reduced_cron_limits: true)

        expect(worker.aggregation_runtime_limiter(runtime_limiter)).to equal(runtime_limiter)
      end
    end
  end
end
