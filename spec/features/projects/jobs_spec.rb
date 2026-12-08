# frozen_string_literal: true

require 'spec_helper'
require 'tempfile'

RSpec.describe 'Jobs', :clean_gitlab_redis_shared_state, feature_category: :groups_and_projects do
  include Gitlab::Routing

  let_it_be_with_refind(:user) { create(:user) }
  let_it_be_with_refind(:project) { create(:project, :repository) }

  let(:pipeline) { create(:ci_pipeline, project: project, sha: project.commit('HEAD').sha) }

  let(:job) { create(:ci_build, :trace_live, pipeline: pipeline) }
  let(:job2) { create(:ci_build) }

  let(:artifacts_file) do
    fixture_file_upload('spec/fixtures/banana_sample.gif', 'image/gif')
  end

  before_all do
    project.add_developer(user)
  end

  before do
    sign_in(user)
  end

  # Job actions render in the panel header actions portal, which is not visible
  # in the test viewport, so click them via JS after locating them.
  def click_panel_action(testid)
    button = find_by_testid(testid, visible: :all)
    execute_script("arguments[0].click()", button)
  end

  describe "GET /:project/jobs" do
    context 'with no jobs' do
      before do
        visit project_jobs_path(project)

        wait_for_requests
      end

      it 'shows the empty state page', :js do
        expect(page).to have_content('Use jobs to automate your tasks')
        expect(page).to have_link('Create CI/CD configuration file', href: project_ci_pipeline_editor_path(project))
      end
    end

    context 'with a job' do
      let!(:job) { create(:ci_build, pipeline: pipeline) }

      context "when visiting old URL" do
        let(:jobs_url) do
          project_jobs_path(project)
        end

        before do
          visit jobs_url.sub('/-/jobs', '/builds')
        end

        it "redirects to new URL" do
          expect(page).to have_current_path(jobs_url, ignore_query: true)
        end
      end
    end
  end

  describe "GET /:project/jobs/:id" do
    context 'when job is running', :js do
      let(:job) { create(:ci_build, :running, pipeline: pipeline) }
      let(:job_url) { project_job_path(project, job) }

      before do
        visit job_url
        wait_for_requests
      end

      context 'job is cancelable' do
        it 'shows cancel button' do
          click_panel_action('cancel-button')

          expect(page).to have_current_path(job_url, ignore_query: true)
        end
      end
    end

    context 'when the job status changes', :js do
      include Spec::Support::Helpers::GraphqlSubscriptionHelpers

      let(:job) { create(:ci_build, :running, pipeline: pipeline) }

      it 'updates the status from the subscription' do
        wait_for_new_graphql_subscription('jobStatusUpdated') { visit project_job_path(project, job) }

        expect(page).to have_css('[data-testid="ci-icon"]', text: 'Running')

        job.success!
        GraphqlTriggers.ci_job_status_updated(job)

        expect(page).to have_css('[data-testid="ci-icon"]', text: 'Passed')
      end
    end

    context "Job from other project" do
      before do
        visit project_job_path(project, job2)
      end

      it { expect(page.status_code).to eq(404) }
    end

    context "Download artifacts", :js do
      before do
        create(:ci_job_artifact, :archive, file: artifacts_file, job: job)
        visit project_job_path(project, job)
      end

      it 'downloads the zip file when user clicks the download button' do
        requests = inspect_requests do
          click_link 'Download'

          # `click_link` triggers a browser-initiated download and returns
          # without waiting for it, so wait until the download request has
          # actually been logged before reading it. Otherwise the request may
          # not have started yet, leaving `artifact_request` nil.
          wait_for('artifact download request') do
            Gitlab::Testing::RequestInspectorMiddleware.requests.any? do |req|
              req.url.include?('artifacts/download')
            end
          end
        end

        artifact_request = requests.find { |req| req.url.include?('artifacts/download') }

        expect(artifact_request.response_headers['Content-Disposition']).to eq(%(attachment; filename="#{job.artifacts_file.filename}"; filename*=UTF-8''#{job.artifacts_file.filename}))
        expect(artifact_request.response_headers['Content-Transfer-Encoding']).to eq("binary")
        expect(artifact_request.response_headers['Content-Type']).to eq("image/gif")
        expect(artifact_request.body).to eq(job.artifacts_file.file.read.b)
      end
    end

    context 'Artifacts expire date', :js do
      before do
        create(:ci_job_artifact, :archive, file: artifacts_file, expire_at: expire_at, job: job)
        job.update!(artifacts_expire_at: expire_at)

        visit project_job_path(project, job)
      end

      context 'when the artifacts expire and are unlocked' do
        let(:expire_at) { Time.zone.now + 7.days }

        before do
          job.pipeline.unlocked!
        end

        it 'keeps artifacts when keep button is clicked' do
          expect(page).to have_content 'The artifacts will be removed in'

          click_link 'Keep'

          expect(page).to have_no_link 'Keep'
          expect(page).to have_no_content 'The artifacts will be removed in'
        end
      end
    end

    context "when visiting old URL" do
      let(:job_url) do
        project_job_path(project, job)
      end

      before do
        visit job_url.sub('/-/jobs', '/builds')
      end

      it "redirects to new URL" do
        expect(page).to have_current_path(job_url, ignore_query: true)
      end
    end

    describe 'HTML trace', :js do
      before do
        job.run!

        visit project_job_path(project, job)
      end

      context 'when job has an initial trace' do
        it 'loads job logs' do
          expect(page).to have_content 'BUILD TRACE'

          job.trace.write(+'a+b') do |stream|
            stream.append(+' and more trace', 11)
          end

          expect(page).to have_content 'BUILD TRACE and more trace'
        end
      end
    end

    context 'Playable manual action' do
      let(:job) { create(:ci_build, :playable, pipeline: pipeline) }

      before do
        visit project_job_path(project, job)
      end

      it 'plays manual action and shows pending status', :js do
        click_button 'Run job'

        wait_for_requests
        expect(page).to have_content('This job has not started yet')
        expect(page).to have_content('This job is in pending state and is waiting to be picked by a runner')
        expect(page).to have_content('pending')
      end
    end

    context 'Delayed job' do
      let(:job) { create(:ci_build, :scheduled, pipeline: pipeline) }

      before do
        visit project_job_path(project, job)
      end

      it 'unschedules delayed job and shows manual action', :js do
        click_link 'Unschedule job'

        wait_for_requests
        expect(page).to have_content('This job requires manual action')
        expect(page).to have_content(
          _(
            'This job does not start automatically and must be started manually. ' \
            'You can add CI/CD variables below for last-minute configuration changes before starting the job.'
          )
        )
        expect(page).to have_button('Run job')
      end
    end
  end

  describe "POST /:project/jobs/:id/cancel", :js do
    context "Job from project" do
      before do
        job.run!
        visit project_job_path(project, job)
        click_panel_action('cancel-button')
      end

      it 'loads the page and shows all needed controls' do
        expect(page).to have_selector('[data-testid="retry-button"]', visible: :all)
      end
    end
  end

  describe "POST /:project/jobs/:id/retry", :js do
    context "Job from project", :js do
      before do
        job.run!
        job.cancel!
        visit project_job_path(project, job)
        wait_for_requests

        click_panel_action('retry-job-link')
      end

      it 'shows the right status and buttons' do
        page.within(find('.js-panel-actions-portal-target', visible: :all)) do
          expect(page).to have_selector('[data-testid="cancel-button"]', visible: :all)
        end
      end
    end

    context "Job that current user is not allowed to retry" do
      before do
        job.run!
        job.cancel!
        project.update!(visibility_level: Gitlab::VisibilityLevel::PUBLIC)

        sign_out(:user)
        sign_in(create(:user))
        visit project_job_path(project, job)
      end

      it 'does not show the Retry button' do
        page.within(find('.js-panel-actions-portal-target', visible: :all)) do
          expect(page).not_to have_content 'Retry'
        end
      end
    end

    context "Job that failed because of a forward deployment failure" do
      let(:job) { create(:ci_build, :forward_deployment_failure, pipeline: pipeline) }

      before do
        visit project_job_path(project, job)
        wait_for_requests

        click_panel_action('retry-job-button')
      end

      it 'retries the job' do
        find_by_testid('retry-button-modal').click

        within_testid 'job-header-content' do
          expect(page).to have_content('Pending')
        end
      end
    end
  end

  describe "GET /:project/jobs/:id/download", :js do
    before do
      visit project_job_path(project, job)
    end

    context "Build from other project" do
      let(:other_job_download_path) { download_project_job_artifacts_path(project, job2) }

      before do
        create(:ci_job_artifact, :archive, file: artifacts_file, job: job2)
      end

      it 'receives 404 from download request' do
        requests = inspect_requests { visit other_job_download_path }

        request = requests.find { |request| request.url == other_job_download_path }

        expect(request).to be_present
        expect(request.status_code).to eq(404)
      end
    end
  end

  describe 'GET /:project/jobs/:id/raw', :js do
    context 'access source' do
      context 'job from project' do
        context 'when job is running' do
          before do
            job.run!
          end

          it 'sends the right headers' do
            requests = inspect_requests do
              visit raw_project_job_path(project, job)
            end

            expect(requests.first.status_code).to eq(200)
            expect(requests.first.response_headers['Content-Type']).to eq('text/plain; charset=utf-8')
            expect(requests.first.response_headers['X-Sendfile']).to eq(job.trace.send(:current_path))
          end
        end

        context 'when job is complete' do
          let(:job) { create(:ci_build, :success, :trace_artifact, pipeline: pipeline) }

          it 'sends the right headers' do
            requests = inspect_requests do
              visit raw_project_job_path(project, job)
            end

            expect(requests.first.status_code).to eq(200)
            expect(requests.first.response_headers['Content-Type']).to eq('text/plain; charset=utf-8')
            expect(requests.first.response_headers['X-Sendfile']).to eq(job.job_artifacts_trace.file.path)
          end
        end
      end

      context 'job from other project' do
        before do
          job2.run!
        end

        it 'sends the right headers' do
          requests = inspect_requests do
            visit raw_project_job_path(project, job2)
          end
          expect(requests.first.status_code).to eq(404)
        end
      end
    end

    context "when visiting old URL" do
      let(:raw_job_url) do
        raw_project_job_path(project, job)
      end

      before do
        visit raw_job_url.sub('/-/jobs', '/builds')
      end

      it "redirects to new URL" do
        expect(page).to have_current_path(raw_job_url, ignore_query: true)
      end
    end
  end

  describe "GET /:project/jobs/:id/trace.json" do
    let(:build) { create(:ci_build, :trace_artifact, pipeline: pipeline) }

    context "Job from project" do
      before do
        visit trace_project_job_path(project, build, format: :json)
      end

      it { expect(page.status_code).to eq(200) }
    end

    context "Job from other project" do
      before do
        visit trace_project_job_path(project, job2, format: :json)
      end

      it { expect(page.status_code).to eq(404) }
    end
  end
end
