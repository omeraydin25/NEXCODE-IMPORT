# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Merge request > User sees merge widget', :js, feature_category: :code_review_workflow do
  include TestReportsHelper
  include ReactiveCachingHelpers

  let(:project) { create(:project, :repository) }
  let(:user) { project.creator }
  let(:merge_request) { create(:merge_request, source_project: project) }

  before do
    project.add_maintainer(user)
    sign_in(user)
  end

  context 'new merge request', :sidekiq_might_not_need_inline do
    before do
      visit project_new_merge_request_path(
        project,
        merge_request: {
          source_project_id: project.id,
          target_project_id: project.id,
          source_branch: 'feature',
          target_branch: 'master'
        })
    end

    it 'shows widget status after creating new merge request' do
      click_button 'Create merge request'

      wait_for_requests

      expect(page).to have_selector('.accept-merge-request')
      expect(find('.accept-merge-request')['disabled']).not_to be(true)
    end
  end

  context 'view merge request' do
    let!(:environment) { create(:environment, project: project) }
    let(:sha)          { project.commit(merge_request.source_branch).sha }
    let(:pipeline)     { create(:ci_pipeline, status: 'success', sha: sha, project: project, ref: merge_request.source_branch) }
    let!(:build)       { create(:ci_build, :with_deployment, :success, environment: environment.name, pipeline: pipeline) }
    let!(:deployment)  { build.deployment }

    before do
      merge_request.update!(head_pipeline: pipeline)
      deployment.update!(status: :success)
      visit project_merge_request_path(project, merge_request)
    end

    it 'allows me to merge', :sidekiq_inline, quarantine: 'https://gitlab.com/gitlab-org/quality/test-failure-issues/-/issues/9382' do
      wait_for_requests
      click_button 'Merge'

      expect(page).to have_content("Merged by #{user.name}", wait: 10.seconds)
    end
  end

  context 'view merge request with failed GitLab CI pipelines' do
    before do
      commit_status = create(:commit_status, project: project, status: 'failed')
      pipeline = create(
        :ci_pipeline,
        project: project,
        sha: merge_request.diff_head_sha,
        ref: merge_request.source_branch,
        status: 'failed',
        statuses: [commit_status],
        head_pipeline_of: merge_request
      )
      create(:ci_build, :pending, pipeline: pipeline)

      visit project_merge_request_path(project, merge_request)
    end

    it 'shows a confirmation modal and allows me to merge with a failed pipeline' do
      # Wait for the `ci_status` and `merge_check` requests
      wait_for_requests

      click_button 'Merge…'

      expect(page).to have_selector('[data-testid="merge-failed-pipeline-confirmation-dialog"]', visible: :visible)

      within_testid('merge-failed-pipeline-confirmation-dialog') do
        click_button 'Merge unverified changes'
      end

      expect(find_by_testid('merging-state')).to have_content('Merging!')
    end
  end

  context 'merge error' do
    before do
      allow_any_instance_of(Repository).to receive(:merge).and_return(false)
      visit project_merge_request_path(project, merge_request)
    end

    it 'updates the MR widget', :sidekiq_might_not_need_inline, quarantine: 'https://gitlab.com/gitlab-org/quality/test-failure-issues/-/issues/16798' do
      page.within('.mr-state-widget') do
        click_button 'Merge'
      end

      expect(page).to have_content('An error occurred while merging')
    end
  end

  context 'when merge request has test reports' do
    let!(:head_pipeline) do
      create(
        :ci_pipeline,
        :success,
        project: project,
        ref: merge_request.source_branch,
        sha: merge_request.diff_head_sha
      )
    end

    before do
      stub_feature_flags(merge_request_reports_widget_group: false)
      merge_request.update!(head_pipeline_id: head_pipeline.id)
    end

    context 'when test reports have been parsed correctly' do
      let(:serialized_data) do
        {
          status: :parsed,
          data: TestReportsComparerSerializer
            .new(project: project)
            .represent(comparer)
        }
      end

      before do
        allow_any_instance_of(MergeRequest)
          .to receive(:has_test_reports?).and_return(true)
        allow_any_instance_of(MergeRequest)
          .to receive(:compare_test_reports).and_return(serialized_data)

        visit project_merge_request_path(project, merge_request)
      end

      context 'when a new failures exists' do
        let(:base_reports) do
          Gitlab::Ci::Reports::TestReport.new.tap do |reports|
            reports.get_suite('rspec').add_test_case(create_test_case_rspec_success)
            reports.get_suite('junit').add_test_case(create_test_case_java_success)
          end
        end

        let(:head_reports) do
          Gitlab::Ci::Reports::TestReport.new.tap do |reports|
            reports.get_suite('rspec').add_test_case(create_test_case_rspec_success)
            reports.get_suite('junit').add_test_case(create_test_case_java_failed)
          end
        end

        it 'shows the new failure in the summary and its details on the report', :aggregate_failures do
          within_testid('widget-extension') do
            expect(page).to have_content('Test summary: 1 failed, 2 total tests')

            click_link 'View report'
          end

          within_testid('sections') do
            expect(page).to have_content('rspec: no changed test results, 1 total test')
            expect(page).to have_content('junit: 1 failed, 1 total test')
            expect(page).to have_content('New')
            expect(page).to have_content('addTest')

            click_button 'View details'
          end

          within_testid('test-case-details-modal') do
            expect(page).to have_content('addTest')
            expect(page).to have_content('6.66')
            expect(page).to have_content(sample_java_failed_message.gsub(/\s+/, ' ').strip)
          end
        end
      end

      def comparer
        Gitlab::Ci::Reports::TestReportsComparer.new(base_reports, head_reports)
      end
    end
  end
end
