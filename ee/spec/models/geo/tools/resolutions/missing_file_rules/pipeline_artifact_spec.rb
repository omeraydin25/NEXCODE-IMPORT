# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Geo::Tools::Resolutions::MissingFileRules::PipelineArtifact, feature_category: :geo_replication do
  subject(:rule) { described_class.new(types: %w[pipeline_artifact]) }

  let_it_be(:group) { create(:group, name: "test_group") }
  let_it_be(:project) { create(:project, namespace: group, path: "test_project") }
  let(:model_record) { build_stubbed(:ci_pipeline_artifact, project: project) }

  describe '#dump_extras' do
    it 'includes the correct project_path' do
      expect(rule.dump_extras(model_record)).to eq({ project_path: "test_group/test_project" })
    end

    it 'returns nil when the project is empty' do
      allow(model_record).to receive(:project).and_return(nil)
      expect(rule.dump_extras(model_record)).to eq({ project_path: nil })
    end
  end

  describe "#keep?" do
    let(:code_quality) { create(:ci_pipeline_artifact, :with_codequality_mr_diff_report, project: project) }
    let(:pipeline_variables_artifact) { create(:ci_pipeline_artifact, :with_pipeline_variables, project: project) }

    it 'destroys report artifacts and keeps pipeline variables artifacts', :aggregate_failures do
      expect(rule.keep?(model_record)).to be false
      expect(rule.keep?(code_quality)).to be false
      expect(rule.keep?(pipeline_variables_artifact)).to be true
    end

    context 'with only pipeline_variables' do
      subject(:rule) { described_class.new(types: %w[pipeline_variables]) }

      it 'destroys only pipeline variables artifacts', :aggregate_failures do
        expect(rule.keep?(model_record)).to be true
        expect(rule.keep?(code_quality)).to be true
        expect(rule.keep?(pipeline_variables_artifact)).to be false
      end
    end

    context 'with pipeline_variables opted in' do
      subject(:rule) { described_class.new(types: %w[pipeline_artifact pipeline_variables]) }

      it 'destroys pipeline variables artifacts too', :aggregate_failures do
        expect(rule.keep?(model_record)).to be false
        expect(rule.keep?(code_quality)).to be false
        expect(rule.keep?(pipeline_variables_artifact)).to be false
      end

      it 'keeps a file type that cannot be opted in' do
        allow(model_record).to receive(:file_type).and_return('future_type')

        expect(rule.keep?(model_record)).to be true
      end

      it 'keeps pipeline artifacts with a nil project' do
        allow(model_record).to receive(:project).and_return(nil)

        expect(rule.keep?(model_record)).to be true
      end
    end
  end

  describe '#describe' do
    context 'when the file type is destroyed by pipeline_artifact' do
      it 'returns the plain line' do
        expect(rule.describe(model_record))
          .to eq("Ci::PipelineArtifact ##{model_record.id} (code_coverage) test_group/test_project")
      end

      it 'is kept when the project is empty' do
        allow(model_record).to receive(:project).and_return(nil)

        expect(rule.describe(model_record))
          .to eq(
            "Ci::PipelineArtifact ##{model_record.id} (code_coverage) kept: has no associated project."
          )
      end
    end

    it 'names pipeline_artifact as the TYPES value that destroys a kept report artifact' do
      rule = described_class.new(types: %w[pipeline_variables])

      expect(rule.describe(model_record)).to end_with('kept: Add TYPES=pipeline_artifact to destroy it.')
    end

    it 'warns that a pipeline variables artifact holds the only copy of the variables' do
      artifact = build_stubbed(:ci_pipeline_artifact, :with_pipeline_variables, project: project)

      expect(rule.describe(artifact))
        .to include(
          'kept', 'only copy of the pipeline variables', 'Add TYPES=pipeline_artifact,pipeline_variables to destroy it.'
        )
    end

    it 'explains why a file type that cannot be opted in is kept' do
      allow(model_record).to receive(:file_type).and_return('future_type')

      expect(rule.describe(model_record)).to end_with('kept: its file type is not known to be safe to destroy.')
    end
  end
end
