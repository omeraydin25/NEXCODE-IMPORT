# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Projects::Security::ScannedResourcesController,
  :clean_gitlab_redis_rate_limiting, feature_category: :dynamic_application_security_testing do
  let_it_be(:project) { create(:project, :small_repo) }
  let_it_be(:user) { create(:user, developer_of: project) }

  let(:pipeline) { create(:ci_pipeline, project: project, ref: 'master', sha: project.commit.id) }
  let(:action_params) { { project_id: project, namespace_id: project.namespace, pipeline_id: pipeline } }

  before do
    stub_licensed_features(dast: true, sast: true, security_dashboard: true)

    sign_in(user)
  end

  describe 'GET index' do
    let(:parsed_csv_data) { CSV.parse(request.body, headers: true) }

    subject(:request) { get :index, params: action_params, format: :csv }

    include_context '"Security and compliance" permissions' do
      let(:valid_request) { request }
    end

    context 'when DAST security scan is found' do
      before do
        create(:ci_build, :success, name: 'dast_job', pipeline: pipeline, project: project) do |job|
          create(:ee_ci_job_artifact, :dast, job: job, project: project)
        end
      end

      it 'returns the CSV data' do
        expect(request).to have_gitlab_http_status(:ok)
        expect(parsed_csv_data.size).to be_positive
      end

      context 'when the pipeline has other security reports' do
        before do
          create(:ci_build, :success, name: 'sast_job', pipeline: pipeline, project: project) do |job|
            create(:ee_ci_job_artifact, :sast, job: job, project: project)
          end
        end

        it 'only parses the DAST report' do
          allow(Gitlab::Ci::Parsers).to receive(:fabricate!).and_call_original

          expect(request).to have_gitlab_http_status(:ok)
          expect(Gitlab::Ci::Parsers).to have_received(:fabricate!)
            .with(satisfy { |type| type.to_s == 'dast' }, any_args)
          expect(Gitlab::Ci::Parsers).not_to have_received(:fabricate!)
            .with(satisfy { |type| type.to_s == 'sast' }, any_args)
        end
      end

      context 'when the limit settings are 0, the default' do
        before do
          Ci::JobArtifact.dast.update_all(size: 1.gigabyte)
        end

        it 'returns the CSV data, however large the artifacts' do
          expect(request).to have_gitlab_http_status(:ok)
          expect(parsed_csv_data.size).to be_positive
        end
      end

      context 'when the DAST artifacts exceed the limits' do
        shared_examples 'rejects the request without parsing' do
          it 'returns unprocessable entity' do
            # fabricate! creates the parser for each report, so no calls means nothing was parsed.
            expect(Gitlab::Ci::Parsers).not_to receive(:fabricate!)

            expect(request).to have_gitlab_http_status(:unprocessable_entity)
            expect(request.body).to eq(_('The DAST reports for this pipeline are too large to export as CSV. ' \
              'Download the DAST report artifact instead.'))
          end

          context 'when the scanned_resources_csv_limits feature flag is disabled' do
            before do
              stub_feature_flags(scanned_resources_csv_limits: false)
            end

            it 'returns the CSV data' do
              expect(request).to have_gitlab_http_status(:ok)
              expect(parsed_csv_data.size).to be_positive
            end
          end
        end

        context 'when there are too many DAST artifacts' do
          before do
            # The factory artifacts are a few KB, under the size limit, so only the count limit is exceeded.
            # The second artifact is on a child pipeline, so the limit only trips if child pipelines are counted.
            stub_application_setting(scanned_resources_artifacts_count_limit: 1)

            child_pipeline = create(:ci_pipeline, :success, child_of: pipeline)
            create(:ci_build, :success, name: 'dast_job_2', pipeline: child_pipeline, project: project) do |job|
              create(:ee_ci_job_artifact, :dast, job: job, project: project)
            end
          end

          it_behaves_like 'rejects the request without parsing'
        end

        context 'when the DAST artifacts are too large' do
          before do
            # The pipeline has one DAST artifact, under the count limit, so only the size limit is exceeded.
            stub_application_setting(scanned_resources_artifacts_size_limit_megabytes: 1)

            Ci::JobArtifact.dast.update_all(size: 2.megabytes)
          end

          it_behaves_like 'rejects the request without parsing'
        end
      end

      context 'when there are more DAST builds than the count limit' do
        before do
          stub_application_setting(scanned_resources_artifacts_count_limit: 1)

          2.times do |index|
            create(:ci_build, :success, name: "dast_job_#{index + 2}", pipeline: pipeline, project: project) do |job|
              create(:ee_ci_job_artifact, :dast, job: job, project: project)
            end
          end
        end

        it 'loads at most one build more than the limit', :aggregate_failures do
          recorder = ActiveRecord::QueryRecorder.new { request }

          expect(recorder.log).to include(a_string_matching(/FROM "p_ci_builds".*LIMIT 2/m))
          expect(response).to have_gitlab_http_status(:unprocessable_entity)
        end
      end

      context 'when the number of DAST artifacts equals the limit' do
        before do
          stub_application_setting(scanned_resources_artifacts_count_limit: 1)
        end

        it 'returns the CSV data' do
          expect(request).to have_gitlab_http_status(:ok)
          expect(parsed_csv_data.size).to be_positive
        end
      end

      context 'when the size of the DAST artifacts equals the limit' do
        before do
          stub_application_setting(scanned_resources_artifacts_size_limit_megabytes: 1)

          Ci::JobArtifact.dast.update_all(size: 1.megabyte)
        end

        it 'returns the CSV data' do
          expect(request).to have_gitlab_http_status(:ok)
          expect(parsed_csv_data.size).to be_positive
        end
      end

      context 'when the user is rate limited' do
        before do
          allow(Gitlab::ApplicationRateLimiter).to receive(:throttled_request?)
            .with(anything, user, :scanned_resources_csv_download, scope: { user: user })
            .and_return(true)
        end

        it 'returns too many requests without parsing' do
          # fabricate! creates the parser for each report, so no calls means nothing was parsed.
          expect(Gitlab::Ci::Parsers).not_to receive(:fabricate!)

          expect(request).to have_gitlab_http_status(:too_many_requests)
        end

        context 'when the scanned_resources_csv_limits feature flag is disabled' do
          before do
            stub_feature_flags(scanned_resources_csv_limits: false)
          end

          it 'returns the CSV data' do
            expect(request).to have_gitlab_http_status(:ok)
          end
        end
      end

      context 'when pipeline_id is from a dangling pipeline' do
        let(:pipeline) do
          create(:ci_pipeline,
            source: :ondemand_dast_scan,
            project: project,
            ref: 'master',
            sha: project.commit.id)
        end

        it 'returns the CSV data' do
          expect(request).to have_gitlab_http_status(:ok)
          expect(parsed_csv_data.size).to be_positive
        end
      end

      context 'when the pipeline id is missing' do
        let(:action_params) { { project_id: project, namespace_id: project.namespace } }

        it 'raises an error when pipeline_id param is missing' do
          expect { request }.to raise_error(ActionController::ParameterMissing)
        end
      end
    end

    context 'when no DAST security scan is found' do
      before do
        create(:ci_build, :success, name: 'sast_job', pipeline: pipeline, project: project) do |job|
          create(:ee_ci_job_artifact, :sast, job: job, project: project)
        end
      end

      it 'returns 404 without reading other security reports' do
        expect(Gitlab::Ci::Parsers).not_to receive(:fabricate!)

        expect(request).to have_gitlab_http_status(:not_found)
      end
    end
  end
end
