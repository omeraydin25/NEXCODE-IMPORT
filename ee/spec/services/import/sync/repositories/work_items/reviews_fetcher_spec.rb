# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Import::Sync::Repositories::WorkItems::ReviewsFetcher, :clean_gitlab_redis_shared_state,
  feature_category: :importers do
  let_it_be(:repository) do
    create(:import_sync_repository, :oauth, provider_full_name: 'example/connected')
  end

  let(:client) { instance_double(Gitlab::GithubImport::Client, api_endpoint: 'https://api.github.com') }
  let(:fetcher) { described_class.new(repository, client: client) }
  let(:host) { 'api.github.com' }

  def review_node(overrides = {})
    {
      fullDatabaseId: '111',
      state: 'APPROVED',
      body: 'lgtm',
      submittedAt: '2024-01-01T00:00:00Z',
      updatedAt: '2024-01-02T00:00:00Z',
      author: { login: 'alice', databaseId: 4 }
    }.merge(overrides)
  end

  def pull_request_data(*nodes, has_next_page: false)
    { reviews: { pageInfo: { hasNextPage: has_next_page }, nodes: nodes } }
  end

  def graphql_response(repository_data)
    { data: { repository: repository_data } }
  end

  def stub_graphql(numbers, response)
    allow(client).to receive(:pull_request_reviews_graphql).with('example/connected', numbers).and_return(response)
  end

  def stub_rest(*numbers)
    numbers.each do |number|
      allow(client).to receive(:pull_request_reviews).with('example/connected', number).and_return([{ id: number }])
    end
  end

  describe '#fetch' do
    subject(:fetch) { fetcher.fetch([1, 2]) }

    context 'when GraphQL succeeds' do
      before do
        stub_graphql([1, 2], graphql_response(pr_1: pull_request_data(review_node), pr_2: pull_request_data))
      end

      it 'returns reviews grouped by pull request number, shaped like the REST response' do
        result = fetch

        expect(result.keys).to contain_exactly(1, 2)
        expect(result[1]).to contain_exactly(
          id: 111,
          state: 'APPROVED',
          body: 'lgtm',
          submitted_at: Time.utc(2024, 1, 1),
          updated_at: Time.utc(2024, 1, 2),
          user: { id: 4, login: 'alice' }
        )
        expect(result[2]).to eq([])
      end

      it 'does not call the REST path' do
        expect(client).not_to receive(:pull_request_reviews)

        fetch
      end

      it 'does not log a REST fallback when GraphQL answered for every pull request' do
        expect(Gitlab::GithubImport::Logger).not_to receive(:info)
        expect(Gitlab::GithubImport::Logger).not_to receive(:warn)

        fetch
      end

      it 'returns timestamps as times, like the REST path' do
        review = fetch[1].first

        expect(review[:submitted_at]).to be_a(Time)
        expect(review[:updated_at]).to be_a(Time)
      end
    end

    context 'when a review has a missing submission time' do
      before do
        stub_graphql([1, 2], graphql_response(pr_1: pull_request_data(review_node(submittedAt: nil)),
          pr_2: pull_request_data))
      end

      it 'keeps the submission time empty' do
        expect(fetch[1].first[:submitted_at]).to be_nil
      end
    end

    context 'when a review has an ID GraphQL sends as a 64-bit number string' do
      before do
        stub_graphql([1, 2], graphql_response(pr_1: pull_request_data(review_node(fullDatabaseId: '4398046511104')),
          pr_2: pull_request_data))
      end

      it 'returns it as an integer, like the REST ID' do
        expect(fetch[1].first[:id]).to eq(4_398_046_511_104)
      end
    end

    context 'when a review was written by a bot' do
      let(:bot) { { __typename: 'Bot', login: 'copilot-pull-request-reviewer', databaseId: 175_728_472 } }

      before do
        stub_graphql([1, 2], graphql_response(
          pr_1: pull_request_data(review_node(author: bot)), pr_2: pull_request_data
        ))
      end

      it 'names the bot as REST does, with the [bot] suffix GraphQL leaves out' do
        expect(fetch[1].first[:user]).to eq(id: 175_728_472, login: 'copilot-pull-request-reviewer[bot]')
      end
    end

    context 'when a review was written by a user' do
      let(:user) { { __typename: 'User', login: 'alice', databaseId: 4 } }

      before do
        stub_graphql([1, 2], graphql_response(
          pr_1: pull_request_data(review_node(author: user)), pr_2: pull_request_data
        ))
      end

      it 'keeps the login as it is' do
        expect(fetch[1].first[:user]).to eq(id: 4, login: 'alice')
      end
    end

    context 'when a review was written by a deleted user' do
      before do
        stub_graphql([1, 2], graphql_response(pr_1: pull_request_data(review_node(author: nil)),
          pr_2: pull_request_data))
      end

      it 'keeps the review without an author' do
        expect(fetch[1].first[:user]).to be_nil
      end
    end

    context 'when GraphQL cannot answer for some pull requests' do
      before do
        stub_rest(1)
      end

      it 'reads a pull request that GraphQL could not find over REST, and keeps the others' do
        stub_graphql([1, 2], {
          data: { repository: { pr_1: nil, pr_2: pull_request_data(review_node) } },
          errors: [{ type: 'NOT_FOUND', path: %w[repository pr_1], message: 'Could not resolve to a PullRequest' }]
        })

        result = fetch

        expect(result[1]).to eq([{ id: 1 }])
        expect(result[2].pluck(:id)).to eq([111])
        expect(client).not_to have_received(:pull_request_reviews).with('example/connected', 2)
      end

      it 'reads every pull request over REST when GraphQL cannot find the repository' do
        stub_rest(2)
        stub_graphql([1, 2], { data: { repository: nil }, errors: [{ type: 'NOT_FOUND', message: 'No repository' }] })

        expect(fetch).to eq(1 => [{ id: 1 }], 2 => [{ id: 2 }])
        expect(described_class.graphql_unavailable?(host)).to be(false)
      end

      it 'reads a pull request with more reviews than one GraphQL page over REST' do
        stub_graphql([1, 2], graphql_response(pr_1: pull_request_data(review_node, has_next_page: true),
          pr_2: pull_request_data(review_node)))

        result = fetch

        expect(result[1]).to eq([{ id: 1 }])
        expect(result[2].pluck(:id)).to eq([111])
      end

      it 'reads a pull request with a missing review over REST' do
        stub_graphql([1, 2], graphql_response(pr_1: pull_request_data(review_node, nil),
          pr_2: pull_request_data(review_node)))

        expect(fetch[1]).to eq([{ id: 1 }])
      end

      it 'reads a pull request without a review list over REST' do
        stub_graphql([1, 2], graphql_response(pr_1: { reviews: nil }, pr_2: pull_request_data(review_node)))

        expect(fetch[1]).to eq([{ id: 1 }])
      end

      it 'reads a pull request with a review that has no usable ID over REST' do
        stub_graphql([1, 2], graphql_response(pr_1: pull_request_data(review_node(fullDatabaseId: nil)),
          pr_2: pull_request_data(review_node)))

        expect(fetch[1]).to eq([{ id: 1 }])
      end

      it 'reads a pull request with a review whose update time does not parse over REST' do
        stub_graphql([1, 2], graphql_response(pr_1: pull_request_data(review_node(updatedAt: 'garbage')),
          pr_2: pull_request_data(review_node)))

        expect(fetch[1]).to eq([{ id: 1 }])
      end

      it 'reads a pull request with a review whose update time is out of range over REST' do
        stub_graphql([1, 2], graphql_response(pr_1: pull_request_data(review_node(updatedAt: '2026-13-45T99:00:00Z')),
          pr_2: pull_request_data(review_node)))

        expect(fetch[1]).to eq([{ id: 1 }])
      end

      it 'reads a pull request with a review that has no update time over REST' do
        stub_graphql([1, 2], graphql_response(pr_1: pull_request_data(review_node(updatedAt: nil)),
          pr_2: pull_request_data(review_node)))

        expect(fetch[1]).to eq([{ id: 1 }])
      end

      it 'reads a pull request with a review whose submission time does not parse over REST' do
        stub_graphql([1, 2], graphql_response(pr_1: pull_request_data(review_node(submittedAt: 'garbage')),
          pr_2: pull_request_data(review_node)))

        expect(fetch[1]).to eq([{ id: 1 }])
      end

      it 'reads a pull request with a review author that has no database ID over REST' do
        stub_graphql([1, 2], graphql_response(
          pr_1: pull_request_data(review_node(author: { login: 'some-enterprise-user' })),
          pr_2: pull_request_data(review_node)
        ))

        expect(fetch[1]).to eq([{ id: 1 }])
      end

      it 'logs which pull requests were read over REST' do
        stub_graphql([1, 2], graphql_response(pr_1: nil, pr_2: pull_request_data))

        expect(Gitlab::GithubImport::Logger).to receive(:info).with(
          hash_including(message: a_string_matching(/REST/), pull_request_numbers: [1])
        )

        fetch
      end
    end

    context 'when GraphQL returns an undefinedField schema error' do
      before do
        stub_graphql([1, 2], errors: [
          { message: "Field 'fullDatabaseId' doesn't exist", extensions: { code: 'undefinedField' } }
        ])
        stub_rest(1, 2)
      end

      it 'falls back to REST for every pull request on the page' do
        expect(fetch).to eq(1 => [{ id: 1 }], 2 => [{ id: 2 }])
      end

      it 'tracks the error' do
        expect(Gitlab::ErrorTracking).to receive(:track_exception).with(
          an_instance_of(Import::Sync::Errors::PullRequestReviewsGraphqlError),
          hash_including(provider_host: host)
        )

        fetch
      end

      it 'logs the fallback' do
        expect(Gitlab::GithubImport::Logger).to receive(:warn).with(
          hash_including(message: a_string_matching(/graphql/i), provider_host: host)
        )

        fetch
      end

      it 'caches GraphQL as unavailable for the host' do
        fetch

        expect(described_class.graphql_unavailable?(host)).to be(true)
      end
    end

    context 'when GraphQL returns an error that is not a schema error and no data' do
      before do
        stub_graphql([1, 2], errors: [{ type: 'FORBIDDEN', message: 'Resource not accessible by integration' }])
        stub_rest(1, 2)
      end

      it 'reads the page over REST' do
        expect(fetch).to eq(1 => [{ id: 1 }], 2 => [{ id: 2 }])
      end

      it 'does not cache GraphQL as unavailable for the host, since the error may be specific to this repository' do
        fetch

        expect(described_class.graphql_unavailable?(host)).to be(false)
      end

      it 'tracks the error' do
        expect(Gitlab::ErrorTracking).to receive(:track_exception).with(
          an_instance_of(Import::Sync::Errors::PullRequestReviewsGraphqlError),
          hash_including(provider_host: host)
        )

        fetch
      end
    end

    context 'when GraphQL returns neither data nor errors' do
      before do
        stub_graphql([1, 2], {})
        stub_rest(1, 2)
      end

      it 'reads the page over REST without caching GraphQL as unavailable' do
        expect(fetch).to eq(1 => [{ id: 1 }], 2 => [{ id: 2 }])
        expect(described_class.graphql_unavailable?(host)).to be(false)
      end
    end

    context 'when GraphQL is cached as unavailable for the host' do
      before do
        described_class.mark_graphql_unavailable!(host)
        stub_rest(1, 2)
      end

      it 'skips the GraphQL request entirely and uses REST' do
        expect(client).not_to receive(:pull_request_reviews_graphql)

        expect(fetch).to eq(1 => [{ id: 1 }], 2 => [{ id: 2 }])
      end

      it 'does not extend the window each time it is read' do
        key = described_class.graphql_unavailable_cache_key(host)
        cache_key = Gitlab::Cache::Import::Caching.cache_key_for(key)
        Gitlab::Redis::SharedState.with { |redis| redis.expire(cache_key, 5) }

        described_class.graphql_unavailable?(host)

        ttl = Gitlab::Redis::SharedState.with { |redis| redis.ttl(cache_key) }
        expect(ttl).to be <= 5
      end
    end

    context 'when GraphQL reports that the rate limit was exceeded in the response body' do
      before do
        stub_graphql([1, 2], errors: [{ type: 'RATE_LIMITED', message: 'API rate limit exceeded' }])
      end

      it 'raises a rate limit error, without falling back or caching GraphQL as unavailable' do
        expect(client).not_to receive(:pull_request_reviews)

        expect { fetch }.to raise_error(Gitlab::GithubImport::RateLimitError, /rate limit/)

        expect(described_class.graphql_unavailable?(host)).to be(false)
      end
    end

    context 'when GraphQL raises a rate limit error' do
      before do
        allow(client).to receive(:pull_request_reviews_graphql)
          .and_raise(Gitlab::GithubImport::RateLimitError, 'rate limited')
      end

      it 'does not fall back to REST, and does not cache GraphQL as unavailable' do
        expect(client).not_to receive(:pull_request_reviews)

        expect { fetch }.to raise_error(Gitlab::GithubImport::RateLimitError)

        expect(described_class.graphql_unavailable?(host)).to be(false)
      end
    end

    context 'when GraphQL raises a connection error' do
      before do
        allow(client).to receive(:pull_request_reviews_graphql)
          .and_raise(Gitlab::GithubImport::Client::CLIENT_CONNECTION_ERROR, 'timeout')
      end

      it 'does not fall back to REST, and does not cache GraphQL as unavailable' do
        expect(client).not_to receive(:pull_request_reviews)

        expect { fetch }.to raise_error(Gitlab::GithubImport::Client::CLIENT_CONNECTION_ERROR)

        expect(described_class.graphql_unavailable?(host)).to be(false)
      end
    end

    context 'when GraphQL fails because the query is too big or times out' do
      let(:first_half) { graphql_response(pr_1: pull_request_data(review_node)) }
      let(:second_half) { graphql_response(pr_2: pull_request_data(review_node(fullDatabaseId: '222'))) }

      shared_examples 'retries with smaller batches' do
        it 'asks for each half separately and merges the results' do
          allow(client).to receive(:pull_request_reviews_graphql).with('example/connected', [1]).and_return(first_half)
          allow(client).to receive(:pull_request_reviews_graphql).with('example/connected', [2]).and_return(second_half)

          result = fetch

          expect(result[1].pluck(:id)).to eq([111])
          expect(result[2].pluck(:id)).to eq([222])
          expect(described_class.graphql_unavailable?(host)).to be(false)
        end

        it 'reads the pull requests over REST when the smaller batches fail too, without more GraphQL requests' do
          allow(client).to receive(:pull_request_reviews_graphql).with('example/connected', [1]).and_raise(Octokit::BadGateway)
          allow(client).to receive(:pull_request_reviews_graphql).with('example/connected', [2]).and_raise(Octokit::BadGateway)
          stub_rest(1, 2)

          expect(fetch).to eq(1 => [{ id: 1 }], 2 => [{ id: 2 }])
          expect(client).to have_received(:pull_request_reviews_graphql).exactly(3).times
        end
      end

      context 'with a server error' do
        before do
          allow(client).to receive(:pull_request_reviews_graphql).with('example/connected', [1, 2])
            .and_raise(Octokit::BadGateway)
        end

        it_behaves_like 'retries with smaller batches'
      end

      context 'with a timeout' do
        before do
          allow(client).to receive(:pull_request_reviews_graphql).with('example/connected', [1, 2])
            .and_raise(Faraday::TimeoutError)
        end

        it_behaves_like 'retries with smaller batches'
      end

      context 'with a resource limit error' do
        before do
          stub_graphql([1, 2], errors: [{ type: 'RESOURCE_LIMITS_EXCEEDED', message: 'Query too expensive' }])
        end

        it_behaves_like 'retries with smaller batches'
      end

      context 'with a timeout reported in the error message' do
        before do
          stub_graphql([1, 2], errors: [{
            message: 'Something went wrong while executing your query. This may be the result of a timeout.'
          }])
        end

        it_behaves_like 'retries with smaller batches'
      end

      it 'reads a single pull request that GraphQL keeps failing for over REST' do
        allow(client).to receive(:pull_request_reviews_graphql).and_raise(Octokit::BadGateway)
        stub_rest(1)

        expect(fetcher.fetch([1])).to eq(1 => [{ id: 1 }])
        expect(client).to have_received(:pull_request_reviews_graphql).once
      end

      it 'reads a single pull request that is too big for GraphQL over REST, without caching it as unavailable' do
        stub_graphql([1], errors: [{ type: 'RESOURCE_LIMITS_EXCEEDED', message: 'Query too expensive' }])
        stub_rest(1)

        expect(fetcher.fetch([1])).to eq(1 => [{ id: 1 }])
        expect(described_class.graphql_unavailable?(host)).to be(false)
      end

      it 'does not read a REST failure twice' do
        allow(client).to receive(:pull_request_reviews_graphql).and_raise(Octokit::BadGateway)
        allow(client).to receive(:pull_request_reviews).and_raise(Octokit::BadGateway)

        expect { fetcher.fetch([1]) }.to raise_error(Octokit::BadGateway)
        expect(client).to have_received(:pull_request_reviews).once
      end
    end

    context 'when a lease renewal callback is given' do
      let(:renewals) { [] }
      let(:fetcher) { described_class.new(repository, client: client, renew_lease: -> { renewals << :renewed }) }

      it 'renews the lease before the GraphQL request' do
        stub_graphql([1, 2], graphql_response(pr_1: pull_request_data, pr_2: pull_request_data))

        fetch

        expect(renewals.size).to eq(1)
      end

      it 'renews the lease before each REST request' do
        described_class.mark_graphql_unavailable!(host)
        allow(client).to receive(:pull_request_reviews).and_return([])

        fetch

        expect(renewals.size).to eq(2)
      end
    end
  end
end
