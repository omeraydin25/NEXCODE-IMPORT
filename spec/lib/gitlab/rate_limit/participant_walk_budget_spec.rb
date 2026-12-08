# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::RateLimit::ParticipantWalkBudget, :request_store, feature_category: :team_planning do
  let(:user) { build_stubbed(:user) }
  let(:scope) { { user: user } }

  # @param times [Array<Float>] the clock readings the measurement gets; later calls read the real clock
  # @return [void]
  def stub_walk_clock(*times)
    allow(Gitlab::Metrics::System).to receive(:monotonic_time).and_wrap_original do |original|
      times.empty? ? original.call : times.shift
    end
  end

  describe '.measure' do
    context 'when the request has not started a budget' do
      it 'returns the result of the block without charging anything' do
        expect(Gitlab::ApplicationRateLimiter).not_to receive(:throttled?)

        expect(described_class.measure { :participants }).to eq(:participants)
      end
    end

    context 'when the request has started a budget' do
      before do
        described_class.start(scope)
      end

      it 'charges the seconds the block took to the participant_walk_seconds key', :aggregate_failures do
        stub_walk_clock(10.0, 12.5)

        expect(Gitlab::ApplicationRateLimiter).to receive(:throttled?)
          .with(:participant_walk_seconds, scope: scope, cost: 2.5)

        expect(described_class.measure { :participants }).to eq(:participants)
      end

      it 'charges a nested measurement once, as part of the outer one' do
        stub_walk_clock(10.0, 13.0)

        expect(Gitlab::ApplicationRateLimiter).to receive(:throttled?).once
          .with(:participant_walk_seconds, scope: scope, cost: 3.0)

        described_class.measure { described_class.measure { :participants } }
      end

      it 'charges the time spent when the block raises' do
        stub_walk_clock(10.0, 11.0)

        expect(Gitlab::ApplicationRateLimiter).to receive(:throttled?)
          .with(:participant_walk_seconds, scope: scope, cost: 1.0)

        expect { described_class.measure { raise ArgumentError } }.to raise_error(ArgumentError)
      end

      it 'charges again after a measurement that raised' do
        expect(Gitlab::ApplicationRateLimiter).to receive(:throttled?).twice

        expect { described_class.measure { raise ArgumentError } }.to raise_error(ArgumentError)
        described_class.measure { :participants }
      end

      context 'when charging fails' do
        let(:error) { StandardError.new('charge failed') }

        before do
          allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?).and_raise(error)
        end

        it 'returns the result of the block and tracks the error', :aggregate_failures do
          expect(Gitlab::ErrorTracking).to receive(:track_exception)
            .with(error, rate_limit_key: 'participant_walk_seconds')

          expect(described_class.measure { :participants }).to eq(:participants)
        end

        it 'keeps the exception the block raised' do
          allow(Gitlab::ErrorTracking).to receive(:track_exception)

          expect { described_class.measure { raise ArgumentError } }.to raise_error(ArgumentError)
        end
      end
    end

    context 'when the budget is spent', :clean_gitlab_redis_rate_limiting do
      before do
        stub_application_setting(participant_walk_seconds_limit: 1)
        described_class.start(scope)
        stub_walk_clock(10.0, 12.0)
        described_class.measure { :participants }
      end

      it 'makes the key report the caller as throttled' do
        expect(Gitlab::ApplicationRateLimiter.peek(:participant_walk_seconds, scope: scope)).to be(true)
      end

      it 'does not throttle another caller' do
        other_scope = { user: build_stubbed(:user) }

        expect(Gitlab::ApplicationRateLimiter.peek(:participant_walk_seconds, scope: other_scope)).to be(false)
      end

      context 'when the participant_walk_rate_limit flag is disabled' do
        before do
          stub_feature_flags(participant_walk_rate_limit: false)
        end

        it 'does not report the caller as throttled' do
          expect(Gitlab::ApplicationRateLimiter.peek(:participant_walk_seconds, scope: scope)).to be(false)
        end
      end
    end
  end

  describe '.start' do
    it 'replaces a budget the request started before' do
      other_scope = { ip: '127.0.0.1' }
      described_class.start(scope)
      described_class.start(other_scope)

      expect(Gitlab::ApplicationRateLimiter).to receive(:throttled?)
        .with(:participant_walk_seconds, scope: other_scope, cost: kind_of(Float))

      described_class.measure { :participants }
    end
  end
end
