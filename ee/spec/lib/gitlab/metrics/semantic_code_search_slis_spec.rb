# frozen_string_literal: true

require 'fast_spec_helper'

RSpec.describe Gitlab::Metrics::SemanticCodeSearchSlis, feature_category: :semantic_code_search do
  let(:labels) { { feature_category: :semantic_code_search } }

  describe '.initialize_slis!' do
    context 'when running in an API environment' do
      before do
        allow(Gitlab::Metrics::Environment).to receive(:api?).and_return(true)
      end

      it 'initializes the apdex SLI' do
        expect(Gitlab::Metrics::Sli::Apdex).to receive(:initialize_sli).with(:semantic_code_search, [labels])

        described_class.initialize_slis!
      end

      it 'initializes the error rate SLI' do
        expect(Gitlab::Metrics::Sli::ErrorRate).to receive(:initialize_sli).with(:semantic_code_search, [labels])

        described_class.initialize_slis!
      end
    end

    context 'when not running in an API environment' do
      before do
        allow(Gitlab::Metrics::Environment).to receive(:api?).and_return(false)
      end

      it 'does not initialize the SLIs' do
        expect(Gitlab::Metrics::Sli::Apdex).not_to receive(:initialize_sli)
        expect(Gitlab::Metrics::Sli::ErrorRate).not_to receive(:initialize_sli)

        described_class.initialize_slis!
      end
    end
  end

  describe '.record_apdex' do
    let(:apdex) { instance_double(Gitlab::Metrics::Sli::Apdex, increment: nil) }

    before do
      allow(Gitlab::Metrics::Sli::Apdex).to receive(:[]).with(:semantic_code_search).and_return(apdex)
      allow(Gitlab::AppJsonLogger).to receive(:info)
    end

    it 'counts a search under the target as a success' do
      expect(apdex).to receive(:increment).with(labels: labels, success: true)

      described_class.record_apdex(elapsed: described_class::TARGET_S - 0.1)
    end

    it 'counts a search over the target as a failure' do
      expect(apdex).to receive(:increment).with(labels: labels, success: false)

      described_class.record_apdex(elapsed: described_class::TARGET_S + 0.1)
    end

    it 'logs the measurement' do
      expect(Gitlab::AppJsonLogger).to receive(:info).with(
        message: 'Semantic Code Search Apdex SLI',
        duration_s: 1.5,
        target_s: described_class::TARGET_S,
        success: true
      )

      described_class.record_apdex(elapsed: 1.5)
    end

    it 'uses the 5s target the endpoint declares via urgency :low' do
      low = ::Gitlab::EndpointAttributes::Config::REQUEST_URGENCIES[:low]

      expect(described_class::TARGET_S).to eq(low.duration)
    end
  end

  describe '.record_error_rate' do
    let(:error_rate) { instance_double(Gitlab::Metrics::Sli::ErrorRate, increment: nil) }

    before do
      allow(Gitlab::Metrics::Sli::ErrorRate).to receive(:[]).with(:semantic_code_search).and_return(error_rate)
      allow(Gitlab::AppJsonLogger).to receive(:info)
    end

    it 'records an error' do
      expect(error_rate).to receive(:increment).with(labels: labels, error: true)

      described_class.record_error_rate(error: true)
    end

    it 'records a success' do
      expect(error_rate).to receive(:increment).with(labels: labels, error: false)

      described_class.record_error_rate(error: false)
    end

    it 'logs the measurement' do
      expect(Gitlab::AppJsonLogger).to receive(:info).with(
        message: 'Semantic Code Search Error Rate SLI',
        is_error: true
      )

      described_class.record_error_rate(error: true)
    end
  end
end
