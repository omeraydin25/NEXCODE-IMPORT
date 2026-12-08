# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::SidekiqMiddleware::Throttling::RecoveryService, feature_category: :scalability do
  let(:worker_name) { 'TestWorker' }
  let(:recovery_service) { described_class.new(worker_name) }

  before do
    stub_const('TestWorker', Class.new do
      def self.name
        'TestWorker'
      end
      include ApplicationWorker

      concurrency_limit -> { 20 }
    end)
  end

  describe '#execute' do
    let(:decider) { instance_double(Gitlab::SidekiqMiddleware::Throttling::Decider) }
    let(:concurrency_limit_service) { Gitlab::SidekiqMiddleware::ConcurrencyLimit::ConcurrencyLimitService }
    let(:tracker) { instance_double(Gitlab::SidekiqMiddleware::Throttling::Tracker) }

    before do
      allow(Gitlab::SidekiqMiddleware::Throttling::Decider).to receive(:new).with(worker_name).and_return(decider)
      allow(Gitlab::SidekiqMiddleware::Throttling::Tracker).to receive(:new).with(worker_name).and_return(tracker)
      allow(concurrency_limit_service).to receive_messages(adaptive_limit: 10, override_active?: false)
      allow(concurrency_limit_service).to receive(:set_current_limit!)
      allow(tracker).to receive(:remove_from_throttled_list!)
    end

    context 'when worker needs throttling' do
      before do
        allow(decider).to receive(:execute).and_return(
          Gitlab::SidekiqMiddleware::Throttling::Decider::Decision.new(true,
            Gitlab::SidekiqMiddleware::Throttling::Strategy::SoftThrottle)
        )
      end

      it 'does not recover the worker' do
        expect(concurrency_limit_service).not_to receive(:set_current_limit!)
        expect(tracker).not_to receive(:remove_from_throttled_list!)

        recovery_service.execute
      end
    end

    context 'when an operator override is active' do
      before do
        allow(concurrency_limit_service).to receive(:override_active?).with(worker_name).and_return(true)
      end

      it 'preserves adaptive state', :aggregate_failures do
        expect(decider).not_to receive(:execute)
        expect(concurrency_limit_service).not_to receive(:set_current_limit!)
        expect(tracker).not_to receive(:remove_from_throttled_list!)

        recovery_service.execute
      end
    end

    context 'when worker does not need throttling' do
      before do
        allow(decider).to receive(:execute).and_return(
          Gitlab::SidekiqMiddleware::Throttling::Decider::Decision.new(false,
            Gitlab::SidekiqMiddleware::Throttling::Strategy::None, 'no_throttle_signal')
        )
      end

      it 'does not log recovery or remove tracking when an override races with the write', :aggregate_failures do
        allow(concurrency_limit_service).to receive(:set_current_limit!).and_return(0)
        expect(Sidekiq.logger).not_to receive(:info)
        expect(tracker).not_to receive(:remove_from_throttled_list!)

        recovery_service.execute
      end

      it 'recovers the worker' do
        expect(concurrency_limit_service).to receive(:set_current_limit!).with(worker_name, limit: 11)
        expect(Sidekiq.logger).to receive(:info).with(
          message: "Recovering concurrency limit for #{worker_name}",
          recovery_strategy: "GradualRecovery",
          recovery_reason: 'no_throttle_signal',
          class: worker_name,
          previous_concurrency_limit: 10,
          new_concurrency_limit: 11,
          max_concurrency_limit: 20
        )
        expect(tracker).not_to receive(:remove_from_throttled_list!)

        recovery_service.execute
      end

      context 'when current limit is already max limit' do
        before do
          allow(concurrency_limit_service).to receive(:adaptive_limit).and_return(20)
        end

        it 'does not change the limit' do
          expect(concurrency_limit_service).to receive(:set_current_limit!).with(worker_name, limit: 20)
          expect(tracker).to receive(:remove_from_throttled_list!)

          recovery_service.execute
        end
      end

      context 'when new limit reaches max limit' do
        before do
          allow(concurrency_limit_service).to receive(:adaptive_limit).and_return(19)
        end

        it 'removes the worker from throttled list' do
          expect(concurrency_limit_service).to receive(:set_current_limit!).with(worker_name, limit: 20)
          expect(tracker).to receive(:remove_from_throttled_list!)

          recovery_service.execute
        end
      end
    end
  end

  context 'when the recovering process has no positive max limit', :clean_gitlab_redis_queues_metadata do
    let(:concurrency_limit_service) { Gitlab::SidekiqMiddleware::ConcurrencyLimit::ConcurrencyLimitService }
    let(:tracker) { Gitlab::SidekiqMiddleware::Throttling::Tracker.new(worker_name) }

    before do
      allow_next_instance_of(Gitlab::SidekiqMiddleware::Throttling::Decider) do |decider|
        allow(decider).to receive(:execute).and_return(
          Gitlab::SidekiqMiddleware::Throttling::Decider::Decision.new(false,
            Gitlab::SidekiqMiddleware::Throttling::Strategy::None)
        )
      end

      concurrency_limit_service.set_current_limit!(worker_name, limit: 10)
      tracker.record
    end

    shared_examples 'skips recovery' do
      it 'keeps the stored adaptive limit and the throttled-list entry', :aggregate_failures do
        recovery_service.execute

        expect(concurrency_limit_service.new(worker_name).stored_adaptive_limit).to eq(10)
        expect(Gitlab::SidekiqMiddleware::Throttling::Tracker.throttled_workers).to include(worker_name)
      end
    end

    context 'when sidekiq_concurrency_limit_middleware is disabled' do
      before do
        stub_feature_flags(sidekiq_concurrency_limit_middleware: false)
      end

      it_behaves_like 'skips recovery'

      it 'does not leave the worker unlimited once the middleware is re-enabled' do
        recovery_service.execute

        stub_feature_flags(sidekiq_concurrency_limit_middleware: true)

        expect(concurrency_limit_service.current_limit(worker_name)).to eq(10)
      end
    end

    context 'when the worker is paused' do
      before do
        TestWorker.concurrency_limit -> { -1 }
      end

      it_behaves_like 'skips recovery'
    end

    context 'when the worker limit is changed to unlimited' do
      before do
        TestWorker.concurrency_limit -> { 0 }
      end

      it 'releases the adaptive cap and stops tracking the worker', :aggregate_failures do
        expect(concurrency_limit_service.current_limit(worker_name)).to eq(10)

        recovery_service.execute

        expect(concurrency_limit_service.current_limit(worker_name)).to eq(0)
        expect(Gitlab::SidekiqMiddleware::Throttling::Tracker.throttled_workers).not_to include(worker_name)
      end
    end
  end
end
