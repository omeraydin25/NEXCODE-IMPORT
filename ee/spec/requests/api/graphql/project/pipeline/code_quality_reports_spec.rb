# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Query.project(fullPath).pipeline(iid).codeQualityReports', feature_category: :continuous_integration do
  include GraphqlHelpers

  let_it_be(:project) { create(:project) }
  let_it_be(:current_user) { create(:user) }

  let(:query) do
    %(
      query {
        project(fullPath: "#{project.full_path}") {
          pipeline(iid: "#{pipeline.iid}") {
            codeQualityReports {
              nodes {
                #{all_graphql_fields_for('CodeQualityDegradation')}
              }
            }
          }
        }
      }
    )
  end

  let(:codequality_degradations) { graphql_data_at(:project, :pipeline, :codeQualityReports, :nodes) }

  context 'when pipeline has a code quality report' do
    let_it_be(:pipeline) { create(:ci_pipeline, :success, :with_codequality_reports, project: project) }

    context 'when user is member of the project' do
      before do
        project.add_developer(current_user)
      end

      it 'returns all the code quality degradations' do
        post_graphql(query, current_user: current_user)

        expect(codequality_degradations.size).to eq(3)
      end

      it 'returns all the queried fields', :aggregate_failures do
        post_graphql(query, current_user: current_user)

        codequality_degradations.each do |degradation|
          expect(degradation['description']).not_to be_nil
          expect(degradation['fingerprint']).not_to be_nil
          expect(degradation['severity']).not_to be_nil
          expect(degradation['path']).not_to be_nil
          expect(degradation['line']).not_to be_nil
          expect(degradation['webUrl']).not_to be_nil
          expect(degradation['engineName']).not_to be_nil
        end
      end

      it 'returns all the queried fields ordered by severity', :aggregate_failures do
        post_graphql(query, current_user: current_user)

        codequality_severities = codequality_degradations.map { |degradation| degradation['severity'] }

        expect(codequality_severities).to eq(%w[MAJOR MAJOR MINOR])
      end
    end

    context 'when user is not a member of the project' do
      it 'returns no code quality degradations' do
        post_graphql(query, current_user: current_user)

        expect(codequality_degradations).to be_nil
      end
    end
  end

  context 'when pipeline does not have a code quality report' do
    let_it_be(:pipeline) { create(:ci_pipeline, :success, project: project) }

    before do
      project.add_developer(current_user)
    end

    it 'returns an empty result' do
      post_graphql(query, current_user: current_user)

      expect(codequality_degradations).to be_nil
    end
  end

  context 'when user is member of the project' do
    before do
      project.add_developer(current_user)
    end

    context 'when the report is larger than the size limit' do
      let_it_be(:pipeline) { create(:ci_pipeline, :success, :with_codequality_reports, project: project) }

      before do
        stub_const('Ci::Artifactable::CODEQUALITY_MAX_BYTES', 1.byte)
      end

      it 'returns an error' do
        post_graphql(query, current_user: current_user)

        expect(codequality_degradations).to be_nil
        expect_graphql_errors_to_include [/Code Quality report exceeds the .+ size limit\./]
      end

      context 'when the codequality_report_size_limit feature flag is disabled' do
        before do
          stub_feature_flags(codequality_report_size_limit: false)
        end

        it 'returns the degradations' do
          post_graphql(query, current_user: current_user)

          expect(codequality_degradations.size).to eq(3)
        end
      end
    end

    context 'when both fields are requested' do
      let_it_be(:pipeline) { create(:ci_pipeline, :success, :with_codequality_reports, project: project) }

      let(:query) do
        %(
          query {
            project(fullPath: "#{project.full_path}") {
              pipeline(iid: "#{pipeline.iid}") {
                codeQualityReportSummary { count }
                codeQualityReports { count }
              }
            }
          }
        )
      end

      it 'parses the report once', :aggregate_failures do
        expect(Gitlab::Ci::Parsers::Codequality::CodeClimate).to receive(:new).once.and_call_original

        post_graphql(query, current_user: current_user)

        expect(graphql_data_at(:project, :pipeline, :codeQualityReportSummary, :count)).to eq(3)
        expect(graphql_data_at(:project, :pipeline, :codeQualityReports, :count)).to eq(3)
      end

      context 'when the codequality_report_size_limit feature flag is disabled' do
        before do
          stub_feature_flags(codequality_report_size_limit: false)
        end

        it 'parses the report for each field', :aggregate_failures do
          expect(Gitlab::Ci::Parsers::Codequality::CodeClimate).to receive(:new).twice.and_call_original

          post_graphql(query, current_user: current_user)

          expect(graphql_data_at(:project, :pipeline, :codeQualityReportSummary, :count)).to eq(3)
          expect(graphql_data_at(:project, :pipeline, :codeQualityReports, :count)).to eq(3)
        end
      end
    end
  end
end
