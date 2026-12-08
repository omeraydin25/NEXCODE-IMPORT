# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Merge request > Pipeline widget > Pipeline details', :js, :clean_gitlab_redis_cache, feature_category: :continuous_integration do
  using RSpec::Parameterized::TableSyntax

  let_it_be(:user) { create(:user, :with_namespace) }
  let_it_be(:project) { create(:project, :repository, developers: user) }
  let_it_be_with_reload(:merge_request) { create(:merge_request, source_project: project, target_project: project) }

  before do
    sign_in(user)
  end

  shared_examples 'pipeline row details' do
    context 'with a branch pipeline' do
      let_it_be(:finished_at) { 2.hours.ago }
      let_it_be(:pipeline) do
        create(:ci_pipeline, :success, project: project, ref: merge_request.source_branch,
          sha: merge_request.diff_head_sha, finished_at: finished_at, head_pipeline_of: merge_request)
      end

      let_it_be(:build_stage) { create(:ci_stage, pipeline: pipeline, name: 'build', position: 1, status: 'success') }
      let_it_be(:test_stage) { create(:ci_stage, pipeline: pipeline, name: 'test', position: 2, status: 'success') }
      let_it_be(:compile_job) do
        create(:ci_build, :success, :artifacts, name: 'compile', pipeline: pipeline, ci_stage: build_stage)
      end

      let_it_be(:rspec_job) { create(:ci_build, :success, name: 'rspec', pipeline: pipeline, ci_stage: test_stage) }

      before do
        visit_merge_request
      end

      it 'shows the status, the pipeline link, the commit, the branch and the finished time', :aggregate_failures do
        within_testid('pipeline-container') do
          expect(page).to have_css("a[data-testid='ci-icon'][aria-label='Status: Passed']" \
            "[href='#{project_pipeline_path(project, pipeline)}']")
          expect(page).to have_testid('pipeline-info-container', text: "Pipeline ##{pipeline.id} passed")
          expect(page).to have_link("##{pipeline.id}", href: project_pipeline_path(project, pipeline))

          within_testid('pipeline-details-container') do
            expect(page).to have_text("Pipeline passed for #{pipeline.short_sha} on #{merge_request.source_branch}")
            expect(page).to have_link(pipeline.short_sha, href: project_commit_path(project, pipeline.sha))
            expect(page).to have_link(merge_request.source_branch,
              href: project_tree_path(project, merge_request.source_branch))
            # REST sends milliseconds, so compare the parsed time.
            expect(Time.zone.parse(find('time', text: '2 hours ago')[:datetime])).to be_within(1.second).of(finished_at)
          end
        end
      end

      it 'shows the stages in the mini graph and lists the jobs of a stage', :aggregate_failures do
        within_testid('pipeline-mini-graph') do
          expect(page).to have_css("[aria-label='View Stage: build']")
          expect(page).to have_css("[aria-label='View Stage: test']")

          find("[aria-label='View Stage: build']").click
        end

        within_testid('pipeline-mini-graph-dropdown-menu-list') do
          expect(page).to have_link('compile', href: project_job_path(project, compile_job))
        end
      end

      it 'lists the downloadable artifacts' do
        within_testid('pipeline-container') do
          within_testid('artifacts-dropdown') do
            click_button 'Artifacts'

            expect(page).to have_link('compile:archive',
              href: fast_download_project_job_artifacts_path(project, compile_job, file_type: :archive))
          end
        end
      end

      it 'shows no event type help popover' do
        within_testid('pipeline-container') do
          expect(page).to have_testid('pipeline-info-container', text: "Pipeline ##{pipeline.id}")
          expect(page).to have_no_css('button[aria-label^="What is a"]')
        end
      end
    end

    context 'with upstream and downstream pipelines' do
      let_it_be(:pipeline) do
        create(:ci_pipeline, :running, project: project, ref: merge_request.source_branch,
          sha: merge_request.diff_head_sha, head_pipeline_of: merge_request)
      end

      let_it_be(:upstream) { create(:ci_pipeline, :success, project: project, upstream_of: pipeline) }
      let_it_be(:downstream) { create(:ci_pipeline, :failed, child_of: pipeline) }

      before do
        create(:ci_build, :running, pipeline: pipeline)

        visit_merge_request
      end

      it 'shows them around the stages in the mini graph', :aggregate_failures do
        within_testid('pipeline-mini-graph') do
          expect(page).to have_css(
            "[data-testid='pipeline-mini-graph-upstream'][aria-label='#{project.name} - passed']"
          )

          within_testid('pipeline-mini-graph-downstream') do
            expect(page).to have_testid('status_failed_borderless-icon')
          end
        end
      end
    end

    context 'when the source branch was deleted' do
      let(:branch) { 'pipeline-widget-deleted-branch' }
      let(:merge_request) do
        create(:merge_request, source_project: project, target_project: project, source_branch: branch,
          target_branch: 'master')
      end

      before do
        project.repository.add_branch(user, branch, 'feature')
        create(:ci_pipeline, :success, project: project, ref: branch,
          sha: merge_request.diff_head_sha, head_pipeline_of: merge_request)
        project.repository.delete_branch(branch)

        visit_merge_request
      end

      it 'shows the branch name without a link', :aggregate_failures do
        within_testid('pipeline-details-container') do
          expect(page).to have_text("on #{branch}")
          expect(page).to have_no_link(branch)
        end
      end
    end

    describe 'event type help popover' do
      where(:pipeline_trait, :event_type, :title, :content) do
        :detached_merge_request_pipeline | 'Merge request pipeline' |
          'What is a merge request pipeline?' |
          "Merge request pipeline runs on the contents of the merge request's source branch, not the target branch."
        :merged_result_pipeline | 'Merged results pipeline' |
          'What is a merged results pipeline?' |
          'Merged results pipeline runs on the contents of the merge request combined with the contents of the ' \
            'target branch.'
      end

      with_them do
        let!(:pipeline) do
          create(:ci_pipeline, pipeline_trait, :success, merge_request: merge_request, head_pipeline_of: merge_request)
        end

        it 'names the pipeline by its event type, shows no branch, and explains it', :aggregate_failures do
          visit_merge_request

          within_testid('pipeline-container') do
            expect(page).to have_testid('pipeline-info-container', text: "#{event_type} ##{pipeline.id} passed")
            within_testid('pipeline-details-container') do
              expect(page).to have_text("#{event_type} passed")
              expect(page).to have_no_text("on #{merge_request.source_branch}")
            end

            click_button title
          end

          within('.gl-popover') do
            expect(page).to have_text(title)
            expect(page).to have_text(content)
          end
        end
      end
    end

    def visit_merge_request
      visit project_merge_request_path(project, merge_request)
    end
  end

  context 'when the pipeline row uses REST' do
    it_behaves_like 'pipeline row details'
  end
end
