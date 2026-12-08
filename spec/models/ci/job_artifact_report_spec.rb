# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ci::JobArtifactReport, feature_category: :job_artifacts do
  it 'belongs to a job artifact through composite keys, with artifact_report as the inverse' do
    is_expected.to belong_to(:job_artifact).class_name('Ci::JobArtifact')
      .with_query_constraints([:job_artifact_id, :partition_id]).with_primary_key([:id, :partition_id])
      .inverse_of(:artifact_report)
  end

  describe 'validation' do
    it { is_expected.to validate_presence_of(:job_artifact) }
    it { is_expected.to validate_presence_of(:project_id) }
  end

  describe '#validation_error=' do
    it 'truncates validation_error to 255 characters' do
      report = described_class.new
      report.validation_error = 'A' * 1000
      expect(report.validation_error.size).to eq(255)
    end
  end
end
