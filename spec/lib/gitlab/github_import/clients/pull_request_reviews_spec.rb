# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::GithubImport::Clients::PullRequestReviews, feature_category: :importers do
  let(:client) { Gitlab::GithubImport::Client.new('foo') }

  describe '#pull_request_reviews_graphql' do
    let(:pull_request_numbers) { [1, 2] }
    let(:review_fields) do
      'reviews(first: 100) { pageInfo { hasNextPage } nodes { fullDatabaseId state body submittedAt updatedAt ' \
        'author { __typename login ... on Bot { databaseId } ... on Mannequin { databaseId } ' \
        '... on Organization { databaseId } ... on User { databaseId } } } }'
    end

    let(:expected_graphql) do
      'query($owner: String!, $name: String!) { repository(owner: $owner, name: $name) { ' \
        "pr_1: pullRequest(number: 1) { #{review_fields} } " \
        "pr_2: pullRequest(number: 2) { #{review_fields} } } }"
    end

    let(:expected_body) do
      { query: expected_graphql, variables: { owner: 'foo', name: 'bar' } }.to_json
    end

    let(:empty_response) { Sawyer::Resource.new(Sawyer::Agent.new(''), {}) }

    before do
      allow(client).to receive(:with_rate_limit).and_yield
    end

    it 'goes through the client rate limit and authentication handling' do
      allow(client.octokit).to receive(:post).and_return(empty_response)

      client.pull_request_reviews_graphql('foo/bar', pull_request_numbers)

      expect(client).to have_received(:with_rate_limit).once
    end

    it 'posts one aliased pullRequest query per pull request number, with the repository as variables' do
      expect(client.octokit).to receive(:post).with('/graphql', expected_body).and_return(empty_response)

      client.pull_request_reviews_graphql('foo/bar', pull_request_numbers)
    end

    it 'does not put the repository name into the query text' do
      allow(client.octokit).to receive(:post).and_return(empty_response)

      client.pull_request_reviews_graphql('foo/"; evil { x', pull_request_numbers)

      expect(client.octokit).to have_received(:post) do |_path, body|
        parsed = Gitlab::Json::SafeParser.parse(body)

        expect(parsed['query']).not_to include('evil')
        expect(parsed['variables']).to eq('owner' => 'foo', 'name' => '"; evil { x')
      end
    end

    it 'returns the parsed response as a Hash' do
      allow(client.octokit).to receive(:post).and_return(
        Sawyer::Resource.new(Sawyer::Agent.new(''), { data: { repository: { pr_1: { reviews: { nodes: [] } } } } })
      )

      expect(client.pull_request_reviews_graphql('foo/bar', [1])).to eq(
        data: { repository: { pr_1: { reviews: { nodes: [] } } } }
      )
    end

    context 'with the real rate limit handling' do
      before do
        allow(client).to receive(:with_rate_limit).and_call_original
        allow(client.octokit).to receive(:rate_limit).and_return(instance_double(Octokit::RateLimit, remaining: 5000,
          limit: 5000))
      end

      it 'retries a connection error once per attempt, not once per nested retry layer' do
        calls = 0
        allow(client.octokit).to receive(:post) do
          calls += 1
          raise Gitlab::GithubImport::Client::CLIENT_CONNECTION_ERROR, 'execution expired'
        end

        expect { client.pull_request_reviews_graphql('foo/bar', pull_request_numbers) }
          .to raise_error(Gitlab::GithubImport::Client::CLIENT_CONNECTION_ERROR)
        expect(calls).to eq(3)
      end

      it 'raises a rate limit error when GitHub reports one' do
        allow(client.octokit).to receive(:post).and_raise(Octokit::TooManyRequests.new(body: 'primary'))
        allow(client.octokit).to receive(:rate_limit).and_return(
          instance_double(Octokit::RateLimit, remaining: 5000, limit: 5000, resets_in: 10)
        )

        expect { client.pull_request_reviews_graphql('foo/bar', pull_request_numbers) }
          .to raise_error(Gitlab::GithubImport::RateLimitError)
      end
    end

    context 'when the host is not api.github.com' do
      it 'uses the /api/graphql path for a self-hosted instance' do
        allow(client).to receive(:api_endpoint).and_return('https://github.kittens.com')

        expect(client.octokit).to receive(:post).with('/api/graphql', expected_body).and_return(empty_response)

        client.pull_request_reviews_graphql('foo/bar', pull_request_numbers)
      end
    end

    context 'with more than 50 pull request numbers' do
      it 'raises an error, since callers must batch to the documented limit' do
        expect do
          client.pull_request_reviews_graphql('foo/bar', (1..51).to_a)
        end.to raise_error(ArgumentError, /50/)
      end
    end

    context 'with a pull request number that is not an integer' do
      it 'raises instead of building a query from it' do
        expect do
          client.pull_request_reviews_graphql('foo/bar', ['1) { evil }'])
        end.to raise_error(ArgumentError)
      end
    end
  end
end
