# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Vulnerabilities::FindingCustomRiskScore, feature_category: :vulnerability_management do
  describe 'associations' do
    it { is_expected.to belong_to(:finding).required }
    it { is_expected.to belong_to(:project).required }
  end

  describe 'validations' do
    subject { build(:vulnerability_finding_custom_risk_score) }

    it { is_expected.to validate_presence_of(:risk_score) }
    it { is_expected.to validate_uniqueness_of(:vulnerability_occurrence_id) }

    it 'validates risk_score is between 0.0 and 1.0' do
      is_expected.to validate_numericality_of(:risk_score)
        .is_greater_than_or_equal_to(0.0)
        .is_less_than_or_equal_to(1.0)
    end

    it 'is invalid when project does not match finding project' do
      finding = create(:vulnerabilities_finding)
      other_project = create(:project)

      record = build(
        :vulnerability_finding_custom_risk_score,
        finding: finding,
        project: other_project
      )

      expect(record).to be_invalid
      expect(record.errors[:project_id]).to be_present
    end
  end

  describe '.by_finding_ids' do
    let_it_be(:project) { create(:project) }
    let_it_be(:finding1) { create(:vulnerabilities_finding, project: project) }
    let_it_be(:finding2) { create(:vulnerabilities_finding, project: project) }

    let_it_be(:risk_score1) { create(:vulnerability_finding_custom_risk_score, finding: finding1, project: project) }
    let_it_be(:risk_score2) { create(:vulnerability_finding_custom_risk_score, finding: finding2, project: project) }

    it 'returns records matching the given finding ids' do
      expect(described_class.by_finding_ids([finding1.id])).to contain_exactly(risk_score1)
    end

    it 'returns empty when no ids match' do
      expect(described_class.by_finding_ids([-1])).to be_empty
    end
  end
end
