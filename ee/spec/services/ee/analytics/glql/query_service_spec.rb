# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Analytics::Glql::QueryService, feature_category: :glql do
  let_it_be(:user) { create(:user) }

  let(:service) { described_class.new(current_user: user, original_query: 'type = issue') }

  subject(:execute) { service.execute(query: 'query { __typename }') }

  before do
    Gitlab::Redis::RateLimiting.with(&:flushdb)
    allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?).and_call_original
    allow(GitlabSchema).to receive(:execute).and_raise(error)
  end

  context 'when an Elasticsearch query times out' do
    let(:error) { Elastic::TimeoutError.new('Timeout was reached') }

    it 'returns a timeout result, increments the circuit breaker, and records a query_aborted error',
      :aggregate_failures do
      expect(Gitlab::Metrics::GlqlSlis).to receive(:record_error).with(
        labels: hash_including(error_type: :query_aborted),
        error: true
      )

      expect(execute).to include(errors: [{ message: 'Query timed out' }], timeout_occurred: true)
      expect(Gitlab::ApplicationRateLimiter).to have_received(:throttled?)
        .with(:glql, scope: { query_sha: Digest::SHA256.hexdigest('type = issue') })
    end
  end

  context 'when an Elasticsearch or Faraday error is not a query timeout' do
    where(:error_class, :message) do
      [
        [Gitlab::Search::Client::ConnectionError, 'Couldn\'t connect to server'],
        # Not raised through the Elasticsearch client, so it could come from any Faraday call.
        [Faraday::TimeoutError, 'Timeout was reached']
      ]
    end

    with_them do
      let(:error) { error_class.new(message) }

      it 'returns the exception without incrementing the circuit breaker', :aggregate_failures do
        expect(Gitlab::Metrics::GlqlSlis).to receive(:record_error).with(
          labels: hash_including(error_type: :other),
          error: true
        )

        expect(execute).to include(exception: error, timeout_occurred: false)
        expect(Gitlab::ApplicationRateLimiter).not_to have_received(:throttled?).with(:glql, scope: anything)
      end
    end
  end
end
