# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Graphql::Subscriptions::CapStore, :clean_gitlab_redis_shared_state, feature_category: :api do
  let(:limits) { { per_scope: 2, per_user: 3 } }

  def claim(user_id: 1, scope_id: 10, **opts)
    described_class.claim(subscription: 'workflowEventsUpdated', user_id: user_id, scope_id: scope_id,
      **limits, **opts)
  end

  describe '.claim' do
    it 'grants claims up to the limit on a scope and rejects the next one' do
      expect([claim, claim].map(&:granted?)).to eq([true, true])

      rejected = claim

      expect(rejected).not_to be_granted
      expect(rejected.reason).to eq(:session_cap_exceeded)
    end

    it 'rejects when the user reaches the limit across scopes' do
      claim(scope_id: 1)
      claim(scope_id: 2)
      claim(scope_id: 3)

      rejected = claim(scope_id: 4)

      expect(rejected.reason).to eq(:user_cap_exceeded)
    end

    it 'does not count a rejected claim' do
      claim
      claim
      claim

      expect(claim(scope_id: 20)).to be_granted
    end

    it 'counts users and scopes separately', :aggregate_failures do
      2.times { claim }

      expect(claim(user_id: 2)).to be_granted
      expect(claim(scope_id: 11)).to be_granted
    end

    it 'keeps the keys of a claim in one Redis Cluster slot' do
      slots = claim.redis_keys.map { |key| Gitlab::Instrumentation::RedisClusterValidator.send(:key_slot, key) }

      expect(slots.uniq.size).to eq(1)
    end

    it 'ignores claims older than the max age' do
      2.times { claim }

      travel_to((described_class::MAX_AGE + 1.second).from_now) do
        expect(claim).to be_granted
      end
    end

    context 'when Redis fails' do
      where(:error) { [Redis::CannotConnectError, ConnectionPool::TimeoutError] }

      with_them do
        before do
          allow(Gitlab::Redis::SharedState).to receive(:with).and_raise(error)
        end

        it 'tracks the error and grants the claim' do
          expect(Gitlab::ErrorTracking).to receive(:track_exception).with(instance_of(error))

          expect(claim).to be_granted
        end
      end
    end
  end

  describe '.refresh' do
    it 'keeps refreshed claims alive past the max age' do
      claims = [claim, claim]

      travel_to((described_class::MAX_AGE - 1.minute).from_now) do
        described_class.refresh(claims)
      end

      travel_to((described_class::MAX_AGE + 1.minute).from_now) do
        expect(claim).not_to be_granted
      end
    end

    it 'does not resurrect a released claim' do
      released = claim
      described_class.release([released])

      described_class.refresh([released])

      expect([claim, claim].map(&:granted?)).to eq([true, true])
    end

    it 'does not touch Redis for claims without keys' do
      expect(Gitlab::Redis::SharedState).not_to receive(:with)

      described_class.refresh([described_class::Claim.new(nil, [], nil)])
    end
  end

  describe '.release' do
    it 'frees the slots of the claims' do
      claims = [claim, claim]
      expect(claim).not_to be_granted

      described_class.release(claims)

      expect(claim).to be_granted
    end

    it 'ignores a claim that was never counted' do
      allow(Gitlab::Redis::SharedState).to receive(:with).and_raise(Redis::CannotConnectError)
      allow(Gitlab::ErrorTracking).to receive(:track_exception)

      expect { described_class.release([claim]) }.not_to raise_error
    end
  end
end
