# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::ActiveContext::Queries::Result, feature_category: :semantic_code_search do
  describe '.success' do
    subject(:result) { described_class.success(hits) }

    let(:hits) do
      [
        { path: 'some/path', content: 'some content' },
        { path: 'dummy/path', content: 'dummy content' }
      ]
    end

    it { expect(result).to be_success }
    it { expect(result.status_code).to eq(:ok) }
    it { expect(result.no_hits_reason).to be_nil }
    it { expect(result.hits).to eq(hits) }
    it { expect(result.each.to_a).to eq(hits) }
    it { expect(result.to_a).to eq(hits) }
  end

  describe '.adhoc_indexing_result' do
    subject(:result) do
      described_class.adhoc_indexing_result(
        success: true,
        status_code: :accepted,
        target_class: "Project",
        target_id: "some/path",
        message: "check again later"
      )
    end

    it { expect(result).to be_success }
    it { expect(result.status_code).to eq(:accepted) }
    it { expect(result.no_hits_reason).to eq(:unindexed) }
    it { expect(result.hits).to eq([]) }
    it { expect(result.detail).to eq("Project 'some/path' has no embeddings - check again later") }
  end

  describe '#unindexed?' do
    context 'when `no_hits_reason` is :unindexed' do
      subject(:result) do
        described_class.adhoc_indexing_result(
          success: false,
          status_code: :unprocessable_entity,
          target_class: "Project",
          target_id: "some/path",
          message: "check again later"
        )
      end

      it { expect(result.unindexed?).to be(true) }
    end

    context 'when `no_hits_reason` is nil' do
      subject(:result) { described_class.success([]) }

      it { expect(result.unindexed?).to be(false) }
    end
  end

  describe '#error_detail' do
    context 'when `detail` is present' do
      subject(:result) do
        described_class.adhoc_indexing_result(
          success: false,
          status_code: :unprocessable_entity,
          target_class: "Project",
          target_id: "some/path",
          message: "check again later"
        )
      end

      it { expect(result.error_detail).to eq("Project 'some/path' has no embeddings - check again later") }
    end

    context 'when `detail` is nil' do
      subject(:result) { described_class.success([]) }

      it { expect(result.error_detail).to eq("Unknown error") }
    end
  end

  describe 'rate limited result' do
    subject(:result) do
      described_class.adhoc_indexing_result(
        success: false,
        status_code: status_code,
        target_class: "Project",
        target_id: "some/path",
        message: "check again later",
        extra_details: extra_details
      )
    end

    let(:status_code) { :too_many_requests }
    let(:extra_details) { { rate_limit_name: :semantic_code_search_ad_hoc_indexing } }

    it 'returns the correct values' do
      expect(result.rate_limited?).to be(true)
      expect(result.rate_limit_headers).to eq(
        'Retry-After' => ::Gitlab::ApplicationRateLimiter.period_for(:semantic_code_search_ad_hoc_indexing).to_i,
        'RateLimit-Name' => 'semantic_code_search_ad_hoc_indexing'
      )
    end

    context 'when given rate_limit_name is not defined' do
      let(:extra_details) { { rate_limit_name: :undefined_rate_limit } }

      it 'uses the default Retry-After' do
        expect(result.rate_limit_headers).to eq('Retry-After' => 60, 'RateLimit-Name' => 'undefined_rate_limit')
      end
    end

    context 'when the rate limit has no period' do
      before do
        allow(::Gitlab::ApplicationRateLimiter).to receive(:period_for)
          .with(:semantic_code_search_ad_hoc_indexing).and_return(nil)
      end

      it 'uses the default Retry-After instead of 0' do
        expect(result.rate_limit_headers)
          .to eq('Retry-After' => 60, 'RateLimit-Name' => 'semantic_code_search_ad_hoc_indexing')
      end
    end

    context 'when no rate_limit_name is given' do
      let(:extra_details) { {} }

      it 'returns only the default Retry-After' do
        expect(result.rate_limit_headers).to eq('Retry-After' => 60)
      end
    end

    context 'when result is not rate limited' do
      let(:status_code) { :unprocessable_entity }

      it 'returns the correct values' do
        expect(result.rate_limited?).to be(false)
        expect(result.rate_limit_headers).to eq({})
      end
    end
  end
end
