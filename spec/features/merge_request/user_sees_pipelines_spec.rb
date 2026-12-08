# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Merge request > User sees pipelines', :js, feature_category: :code_review_workflow do
  include Spec::Support::Helpers::GraphqlSubscriptionHelpers

  describe 'pipeline tab', :clean_gitlab_redis_cache do
    let_it_be(:user) { create(:user) }
    let_it_be_with_reload(:project) { create(:project, :repository, developers: user) }

    let(:merge_request) { create(:merge_request, source_project: project, target_project: project) }

    before do
      sign_in(user)
    end

    context 'with pipelines' do
      let!(:pipeline) do
        create(
          :ci_pipeline,
          :success,
          project: merge_request.source_project,
          ref: merge_request.source_branch,
          sha: merge_request.diff_head_sha
        )
      end

      before do
        merge_request.update_attribute(:head_pipeline_id, pipeline.id)
      end

      context 'with a detached merge request pipeline' do
        let(:merge_request) do
          create(:merge_request, :with_detached_merge_request_pipeline,
            source_project: project, target_project: project)
        end

        it 'displays the "Run pipeline" button and increments the pipelines tab badge count without a page reload',
          :sidekiq_inline, :aggregate_failures do
          stub_ci_pipeline_yaml_file(
            YAML.dump({ test: { script: 'test', rules: [{ if: '$CI_MERGE_REQUEST_ID' }] } })
          )

          # The table wrapper registers this subscription when the tab loads. Clicking
          # "Run pipeline" before then would drop the creation event. The MR widget
          # subscribes to the same field under a different operation name, so it
          # can't satisfy this wait.
          visit_pipelines_tab_and_wait_for('ciPipelineCreationRequestsUpdated')

          page.within('.ci-table') { expect(page).to have_testid('pipeline-url-link', count: 2) }
          within('.merge-request-tabs') { expect(page).to have_link('Pipelines 2') }
          expect(page).to have_testid('run-mr-pipeline-button', text: 'Run pipeline')

          click_button 'Run pipeline'

          page.within('.ci-table') { expect(page).to have_testid('pipeline-url-link', count: 3) }
          within('.merge-request-tabs') { expect(page).to have_link('Pipelines 3') }
        end
      end
    end

    context 'with failed jobs', feature_category: :continuous_integration do
      let!(:pipeline) do
        create(
          :ci_pipeline,
          :failed,
          project: project,
          ref: merge_request.source_branch,
          sha: merge_request.diff_head_sha
        )
      end

      let!(:failed_job) { create(:ci_build, :failed, name: 'failed-job-1', pipeline: pipeline) }

      before do
        merge_request.update_attribute(:head_pipeline_id, pipeline.id)
      end

      context 'with a second failed job and a retried failed job' do
        let!(:second_failed_job) do
          create(:ci_build, :failed, name: 'failed-job-2', pipeline: pipeline)
        end

        let!(:retried_job) do
          create(:ci_build, :failed, :retried, name: 'old-failed-job', pipeline: pipeline)
        end

        it 'shows the failed jobs, excluding retried jobs, and refreshes the count and pipeline row on retry',
          :aggregate_failures do
          visit_pipelines_tab

          within_testid('pipeline-table-row', match: :first) do
            expect(page).to have_testid('ci-icon', text: 'Failed')
          end

          within_testid('failed-jobs-card') do
            expect(page).to have_testid('crud-count', text: '2', exact_text: true)
            expect(page).to have_css('[data-testid="toggle-button"][aria-expanded="false"]')
          end

          expand_failed_jobs_widget

          within_testid('failed-jobs-card') do
            expect(page).to have_link('failed-job-1', href: project_job_path(project, failed_job))
            expect(page).to have_testid('job-stage-name', text: 'test')
            expect(page).to have_testid('job-id-link', text: "##{failed_job.id}")
            expect(page).to have_no_content('old-failed-job')
          end

          retry_job('failed-job-1')

          expect(page).to have_content('failed-job-1 job is being retried')

          within_testid('pipeline-table-row', match: :first) do
            expect(page).to have_testid('ci-icon', text: 'Running')
          end

          within_testid('failed-jobs-card') do
            expect(page).to have_testid('crud-count', text: '1', exact_text: true)
            expect(page).to have_testid('widget-row', count: 1)
            expect(page).to have_no_content('failed-job-1')
          end
        end
      end

      context 'when the only failed job is retried' do
        let!(:passed_job) { create(:ci_build, :success, name: 'passed-job', pipeline: pipeline) }

        it 'removes the failed jobs widget after the last failed job is retried', :aggregate_failures do
          visit_pipelines_tab

          expand_failed_jobs_widget
          retry_job('failed-job-1')

          expect(page).to have_content('failed-job-1 job is being retried')
          expect(page).to have_no_testid('failed-jobs-card')

          within_testid('pipeline-table-row', match: :first) do
            expect(page).to have_testid('ci-icon', text: 'Running')
          end
        end
      end

      def expand_failed_jobs_widget
        within_testid('failed-jobs-card') do
          find_by_testid('toggle-button').click
          expect(page).to have_link(failed_job.name)
        end
      end

      def retry_job(job_name)
        within_testid('widget-row', text: job_name) do
          find_by_testid('retry-button').click
        end
      end
    end
  end

  describe 'fork MRs in parent project', :sidekiq_inline do
    include ProjectForksHelper

    let_it_be(:parent_project) { create(:project, :public, :repository) }
    let_it_be(:forked_project) { fork_project(parent_project, developer_in_fork, repository: true, target_project: create(:project, :public, :repository)) }
    let_it_be(:developer_in_parent) { create(:user) }
    let_it_be(:developer_in_fork) { create(:user) }
    let_it_be(:reporter_in_parent_and_developer_in_fork) { create(:user) }

    let(:merge_request) do
      create(
        :merge_request,
        :with_detached_merge_request_pipeline,
        source_project: forked_project,
        source_branch: 'feature',
        target_project: parent_project,
        target_branch: 'master'
      )
    end

    let(:config) do
      { test: { script: 'test', rules: [{ if: '$CI_MERGE_REQUEST_ID' }] } }
    end

    before_all do
      parent_project.add_developer(developer_in_parent)
      parent_project.add_reporter(reporter_in_parent_and_developer_in_fork)
      forked_project.add_developer(developer_in_fork)
      forked_project.add_developer(reporter_in_parent_and_developer_in_fork)
    end

    before do
      stub_ci_pipeline_yaml_file(YAML.dump(config))
      sign_in(actor)
    end

    # rubocop:disable Cop/DestroyAll -- cannot delete due to not-null constraint
    after do
      parent_project.all_pipelines.destroy_all
      forked_project.all_pipelines.destroy_all
    end
    # rubocop:enable Cop/DestroyAll

    context 'when actor is a developer in parent project' do
      let(:actor) { developer_in_parent }

      it 'creates a pipeline in the parent project when user proceeds with the warning' do
        create_merge_request_pipeline
        act_on_security_warning(action: 'Run pipeline')

        check_pipeline(expected_project: parent_project)
        check_head_pipeline(expected_project: parent_project)
      end

      it 'does not create a pipeline in the parent project when user cancels the action', :clean_gitlab_redis_cache, :clean_gitlab_redis_shared_state do
        create_merge_request_pipeline
        act_on_security_warning(action: 'Cancel')

        check_no_new_pipeline_created
      end
    end

    context 'when actor is a developer in fork project' do
      let(:actor) { developer_in_fork }

      it 'creates a pipeline in the fork project' do
        create_merge_request_pipeline

        check_pipeline(expected_project: forked_project)
        check_head_pipeline(expected_project: forked_project)
      end
    end

    context 'when actor is a reporter in parent project and a developer in fork project' do
      let(:actor) { reporter_in_parent_and_developer_in_fork }

      it 'creates a pipeline in the fork project' do
        create_merge_request_pipeline

        check_pipeline(expected_project: forked_project)
        check_head_pipeline(expected_project: forked_project)
      end
    end

    def create_merge_request_pipeline
      visit_pipelines_tab
      click_on('Run pipeline')
    end

    def check_pipeline(expected_project:)
      page.within('.ci-table') do
        expect(page).to have_selector('[data-testid="pipeline-table-row"]', count: 2)

        page.within(first('[data-testid="pipeline-table-row"]')) do
          within_testid('pipeline-url-table-cell') do
            expect(find_by_testid('pipeline-url-link')[:href]).to include(expected_project.full_path)
            expect(page).to have_content('merge request')
          end
          page.within('.pipeline-triggerer') do
            expect(page).to have_link(href: user_path(actor))
          end
        end
      end
    end

    def check_head_pipeline(expected_project:)
      # The widget mounted before the pipeline existed and only refreshes its
      # pipeline data on a poll, so reload rather than switching tabs.
      visit project_merge_request_path(parent_project, merge_request)

      within_testid('pipeline-info-container') do
        expect(page).to have_link(href: %r{/#{Regexp.escape(expected_project.full_path)}/-/pipelines/})
      end
    end

    def act_on_security_warning(action:)
      page.within('#create-pipeline-for-fork-merge-request-modal') do
        expect(page).to have_content('Are you sure you want to run this pipeline?')
        click_button(action)
      end
    end

    def check_no_new_pipeline_created
      page.within('.ci-table') do
        expect(page).to have_selector('[data-testid="pipeline-table-row"]', count: 1)
      end
    end
  end

  describe 'race condition' do
    let(:user) { create(:user) }
    let!(:project) { create(:project, :repository, developers: user) }
    let(:build_push_data) { { ref: 'feature', checkout_sha: TestEnv::BRANCH_SHA['feature'] } }

    let(:merge_request_params) do
      { "source_branch" => "feature", "source_project_id" => project.id,
        "target_branch" => "master", "target_project_id" => project.id, "title" => "A" }
    end

    before do
      sign_in(user)
    end

    context 'when pipeline and merge request were created simultaneously', :delete do
      before do
        stub_ci_pipeline_to_return_yaml_file

        threads = []

        threads << Thread.new do
          Sidekiq::Worker.skipping_transaction_check do
            @merge_request = MergeRequests::CreateService.new(project: project, current_user: user, params: merge_request_params).execute
          end
        end

        threads << Thread.new do
          Sidekiq::Worker.skipping_transaction_check do
            @pipeline = Ci::CreatePipelineService.new(project, user, build_push_data).execute(:push).payload
          end
        end

        threads.each(&:join)
      end

      it 'user sees pipeline in merge request widget', :sidekiq_might_not_need_inline do
        visit project_merge_request_path(project, @merge_request)

        expect(page.find(".ci-widget")).to have_content(TestEnv::BRANCH_SHA['feature'])
        expect(page.find(".ci-widget")).to have_content("##{@pipeline.id}")
      end
    end
  end

  def visit_pipelines_tab
    visit project_merge_request_path(merge_request.target_project, merge_request)
    click_pipelines_tab
  end

  def visit_pipelines_tab_and_wait_for(subscription)
    wait_for_new_graphql_subscription(subscription) do
      visit_pipelines_tab
      # May time out with the local 10s default wait. If so, run with CI_SERVER=1 to get the 30s CI timeout.
      expect(page).to have_testid('pipeline-table-row')
    end
  end

  def click_pipelines_tab
    within('.merge-request-tabs') { click_link('Pipelines') }
  end
end
