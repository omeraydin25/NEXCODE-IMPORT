# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Import::Sync::Repositories::WorkItems::PullRequestPage, feature_category: :importers do
  let(:repository) { instance_double(Import::Sync::Repository, provider_full_name: 'example/connected') }
  let(:client) { instance_double(Gitlab::GithubImport::Client) }
  let(:reconciler) do
    instance_double(Import::Sync::Repositories::WorkItems::ReconcileObjectService, listed_version_applied?: false)
  end

  let(:reviews_fetcher) { instance_double(Import::Sync::Repositories::WorkItems::ReviewsFetcher) }
  let(:calls) { [] }
  let(:issue) { { number: 4, pull_request: nil } }
  let(:pull_request_five) { { number: 5, pull_request: { url: 'redacted' } } }
  let(:pull_request_six) { { number: 6, pull_request: { url: 'redacted' } } }
  let(:provider_issues) { [issue, pull_request_five, pull_request_six] }

  subject(:page) do
    described_class.new(
      provider_issues, reconciler: reconciler, client: client, repository: repository,
      reviews_fetcher: reviews_fetcher, renew_lease: -> { calls << :renew }
    )
  end

  before do
    allow(client).to receive(:pull_request) do |_repo, number|
      calls << :"details_#{number}"
      { number: number }
    end
    allow(reviews_fetcher).to receive(:fetch) do |numbers|
      calls << :"reviews_#{numbers.join('_')}"
      numbers.index_with { |number| [{ id: number * 100 }] }
    end
  end

  describe '#unchanged?' do
    it 'reports whether the issues list shows each pull request as already applied' do
      allow(reconciler).to receive(:listed_version_applied?).with(pull_request_six).and_return(true)

      expect(page.unchanged?(5)).to be(false)
      expect(page.unchanged?(6)).to be(true)
    end

    it 'asks the reconciler once per pull request' do
      page

      expect(reconciler).to have_received(:listed_version_applied?).twice
    end

    it 'does not know about an issue that is not a pull request' do
      expect { page.unchanged?(4) }.to raise_error(KeyError)
    end
  end

  describe '#details' do
    it 'reads the details of the changed pull requests' do
      expect(page.details(5)).to eq(number: 5)
      expect(client).to have_received(:pull_request).with('example/connected', 5)
    end

    it 'does not read a pull request that is already applied' do
      allow(reconciler).to receive(:listed_version_applied?).with(pull_request_six).and_return(true)

      page

      expect(client).not_to have_received(:pull_request).with('example/connected', 6)
      expect { page.details(6) }.to raise_error(KeyError)
    end

    it 'renews the lease before each read' do
      page

      expect(calls).to eq(%i[renew details_5 renew details_6])
    end
  end

  describe '#reviews' do
    it 'reads no review until one is asked for' do
      page

      expect(reviews_fetcher).not_to have_received(:fetch)
    end

    it 'reads the reviews of every changed pull request in one fetch, after reading all their details' do
      expect(page.reviews(5)).to eq([{ id: 500 }])
      expect(page.reviews(6)).to eq([{ id: 600 }])

      # A review submitted after a pull request was read raises its update time, so it is read again next pass.
      # Reading reviews first would let that review go missing for good.
      expect(calls.grep_v(:renew)).to eq(%i[details_5 details_6 reviews_5_6])
    end

    it 'does not read a batch again for the next pull request in it' do
      page.reviews(5)
      page.reviews(6)

      expect(reviews_fetcher).to have_received(:fetch).once
    end

    it 'reads the reviews in batches of the GraphQL query limit' do
      stub_const('Gitlab::GithubImport::Clients::PullRequestReviews::MAX_PULL_REQUESTS_PER_QUERY', 1)

      page.reviews(6)
      page.reviews(5)

      expect(reviews_fetcher).to have_received(:fetch).with([5])
      expect(reviews_fetcher).to have_received(:fetch).with([6])
      expect(reviews_fetcher).to have_received(:fetch).twice
    end

    it 'does not know about a pull request that is not changed' do
      allow(reconciler).to receive(:listed_version_applied?).with(pull_request_six).and_return(true)

      expect { page.reviews(6) }.to raise_error(KeyError)
    end
  end

  context 'when the page has no pull request' do
    let(:provider_issues) { [issue] }

    it 'reads nothing' do
      page

      expect(client).not_to have_received(:pull_request)
      expect(reviews_fetcher).not_to have_received(:fetch)
      expect(calls).to be_empty
    end
  end
end
