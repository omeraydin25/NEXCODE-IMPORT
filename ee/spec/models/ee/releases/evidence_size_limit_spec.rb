# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Releases::EvidenceSizeLimit, feature_category: :release_evidence do
  let_it_be_with_reload(:project) { create(:project) }
  let_it_be(:release) { create(:release, project: project) }
  let_it_be(:pipeline) { create(:ci_pipeline, project: project) }
  let_it_be(:report_builds) { create_list(:ci_build, 2, :test_reports, pipeline: pipeline) }

  describe '#served_bytes' do
    let(:without_pipeline) { described_class.new(release).served_bytes }

    subject(:served_bytes) { described_class.new(release, pipeline: pipeline).served_bytes }

    context 'when report artifacts are included in the evidence' do
      before do
        stub_licensed_features(release_evidence_test_artifacts: true)
      end

      it 'adds the bytes of one entry per report job' do
        expect(served_bytes - without_pipeline).to eq(2 * EE::Releases::EvidenceSizeLimit::REPORT_ARTIFACT_BYTES)
      end
    end

    context 'when report artifacts are not included in the evidence' do
      before do
        stub_licensed_features(release_evidence_test_artifacts: false)
      end

      it 'adds nothing for the pipeline' do
        expect(served_bytes).to eq(without_pipeline)
      end
    end
  end
end
