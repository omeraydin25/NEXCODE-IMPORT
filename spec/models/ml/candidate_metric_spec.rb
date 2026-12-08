# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ml::CandidateMetric, feature_category: :mlops do
  describe 'associations' do
    it { is_expected.to belong_to(:candidate) }
    it { is_expected.to belong_to(:project) }
  end

  describe '.for_candidates' do
    let_it_be(:record) { create(:ml_candidate_metrics) }
    let_it_be(:other_record) { create(:ml_candidate_metrics) }

    it 'returns the metrics of the given candidates' do
      candidates = Ml::Candidate.id_in(record.candidate_id)

      expect(described_class.for_candidates(candidates)).to contain_exactly(record)
    end
  end

  describe 'scope :latest' do
    let_it_be(:candidate) { create(:ml_candidates) }
    let!(:metric1) { create(:ml_candidate_metrics, candidate: candidate) }
    let!(:metric2) { create(:ml_candidate_metrics, candidate: candidate) }
    let!(:metric3) { create(:ml_candidate_metrics, name: metric1.name, candidate: candidate) }

    subject { described_class.latest }

    it 'fetches only the last metric for the name' do
      expect(subject).to match_array([metric2, metric3])
    end
  end

  describe 'scope :most_recent_for_candidate' do
    let_it_be(:candidate) { create(:ml_candidates) }
    let_it_be(:other_candidate) { create(:ml_candidates) }
    let_it_be(:metrics) do
      Array.new(4) do
        create(:ml_candidate_metrics, candidate: other_candidate)
        create(:ml_candidate_metrics, candidate: candidate)
      end
    end

    it 'returns the most recent rows of the candidate, newest first' do
      expect(described_class.most_recent_for_candidate(candidate.id, 3)).to eq(metrics.last(3).reverse)
    end

    it 'returns every row of the candidate when the limit is larger' do
      expect(described_class.most_recent_for_candidate(candidate.id, 10)).to eq(metrics.reverse)
    end
  end

  describe '.latest_by_name' do
    let_it_be(:candidate) { create(:ml_candidates) }
    let_it_be(:other_candidate_metric) { create(:ml_candidate_metrics, name: 'b') }
    let_it_be(:c_old) { create(:ml_candidate_metrics, candidate: candidate, name: 'c') }
    let_it_be(:a) { create(:ml_candidate_metrics, candidate: candidate, name: 'a') }
    let_it_be(:b) { create(:ml_candidate_metrics, candidate: candidate, name: 'b') }
    let_it_be(:c) { create(:ml_candidate_metrics, candidate: candidate, name: 'c') }

    it 'returns the newest row of each name, in name order' do
      expect(described_class.latest_by_name(candidate.id, limit: 10)).to eq([a, b, c])
    end

    it 'returns the first names up to the limit' do
      expect(described_class.latest_by_name(candidate.id, limit: 2)).to eq([a, b])
    end

    it 'returns the names after the given name' do
      expect(described_class.latest_by_name(candidate.id, limit: 10, after_name: 'a')).to eq([b, c])
    end
  end

  describe '.recent_for_names' do
    let_it_be(:candidate) { create(:ml_candidates) }
    let_it_be(:other_candidate_metric) { create(:ml_candidate_metrics, name: 'a') }
    let_it_be(:a) { Array.new(3) { create(:ml_candidate_metrics, candidate: candidate, name: 'a') } }
    let_it_be(:b) { create(:ml_candidate_metrics, candidate: candidate, name: 'b') }
    let_it_be(:c) { create(:ml_candidate_metrics, candidate: candidate, name: 'c') }

    it 'returns the newest rows of each given name, newest first' do
      expect(described_class.recent_for_names(candidate.id, %w[b a], limit: 2)).to eq([a[2], a[1], b])
    end
  end
end
