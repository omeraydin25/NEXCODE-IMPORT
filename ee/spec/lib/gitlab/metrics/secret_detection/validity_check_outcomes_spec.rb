# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Metrics::SecretDetection::ValidityCheckOutcomes, feature_category: :secret_detection do
  let(:counter) { instance_double(Prometheus::Client::Counter) }

  before do
    allow(Gitlab::Metrics).to receive(:counter)
      .with(:validity_check_outcomes_total, anything).and_return(counter)
  end

  describe '.increment' do
    it 'increments the counter with the outcome labels' do
      expect(counter).to receive(:increment).with(
        { token_type: 'AWS', verifier: 'partner', trigger: 'pipeline', outcome: 'started', reason: 'none' },
        1
      )

      described_class.increment(token_type: 'AWS', verifier: :partner, trigger: :pipeline, outcome: :started)
    end

    it 'increments the counter by the given count with the given reason' do
      expect(counter).to receive(:increment).with(
        { token_type: 'gitlab_personal_access_token', verifier: 'gitlab', trigger: 'manual', outcome: 'abandoned',
          reason: 'error' },
        3
      )

      described_class.increment(token_type: 'gitlab_personal_access_token', verifier: :gitlab, trigger: :manual,
        outcome: :abandoned, reason: :error, count: 3)
    end

    context 'with a token type that has no verifier' do
      where(:token_type) do
        ['custom_ruleset_rule_id', '', nil]
      end

      with_them do
        it 'labels it as other' do
          expect(counter).to receive(:increment).with(hash_including(token_type: 'other'), 1)

          described_class.increment(token_type: token_type, verifier: :none, trigger: :pipeline,
            outcome: 'no_vendor_support')
        end
      end
    end

    context 'with a token type whose verifier serves another analyzer' do
      it 'keeps the rule id as the label' do
        expect(counter).to receive(:increment).with(hash_including(token_type: 'Github Personal Access Token'), 1)

        described_class.increment(token_type: 'Github Personal Access Token', verifier: :none, trigger: :pipeline,
          outcome: 'not_checked_by_analyzer')
      end
    end
  end
end
