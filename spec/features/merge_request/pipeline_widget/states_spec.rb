# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Merge request > Pipeline widget > States', :js, :clean_gitlab_redis_cache, feature_category: :continuous_integration do
  include Spec::Support::Helpers::GraphqlSubscriptionHelpers

  let_it_be(:user) { create(:user, :with_namespace) }
  let_it_be_with_reload(:project) { create(:project, :public, :repository, developers: user) }

  let(:merge_request) { create(:merge_request, source_project: project, target_project: project) }
  let(:current_user) { user }

  before do
    # spec_helper turns polling on. Without it, only subscriptions update the widget.
    stub_feature_flags(merge_widget_stop_polling: true)
    sign_in(current_user)
  end

  shared_examples 'a row that checks the pipeline status' do
    it 'shows that it is checking the pipeline status' do
      visit_merge_request

      within_testid('pipeline-container') do
        expect(page).to have_testid('monitoring-pipeline-message', text: 'Checking pipeline status.')
      end
    end
  end

  shared_examples 'a row that explains the missing pipeline' do
    it 'explains that no pipeline ran for the latest commit' do
      visit_merge_request

      within_testid('pipeline-container') do
        expect(page).to have_testid('missing-pipeline-message', text: 'No pipeline ran for the latest commit.')
      end
    end
  end

  def visit_merge_request
    visit project_merge_request_path(project, merge_request)
  end

  # @note A pipeline ran for the previous head commit, then a commit was pushed without a pipeline.
  def merge_request_with_push_without_pipeline(pipeline_source: :push)
    branch = "push-without-pipeline-#{SecureRandom.hex(4)}"
    project.repository.add_branch(user, branch, project.commit('master~1').id)

    merge_request = create(:merge_request, source_project: project, target_project: project,
      source_branch: branch, target_branch: 'feature')
    create(:ci_pipeline, :success, source: pipeline_source, project: project, ref: branch,
      sha: merge_request.diff_head_sha, head_pipeline_of: merge_request)

    project.repository.raw_repository.write_ref("refs/heads/#{branch}", project.commit('master').id)
    project.repository.expire_branches_cache
    merge_request.clear_memoized_shas
    merge_request.reload_diff(user)

    merge_request.reload
  end

  shared_examples 'pipeline row states' do
    context 'when a commit was pushed after the last pipeline' do
      let(:merge_request) { merge_request_with_push_without_pipeline }

      it 'explains that no pipeline ran for the latest commit' do
        visit_merge_request

        within_testid('pipeline-container') do
          expect(page).to have_testid('missing-pipeline-message', text: 'No pipeline ran for the latest commit.')
          expect(page).to have_link(href: help_page_path('ci/debugging.md'))
        end
      end

      context 'when an external CI reports the pipelines' do
        let(:merge_request) { merge_request_with_push_without_pipeline(pipeline_source: :external) }

        before do
          create(:jenkins_integration, project: project)
        end

        it_behaves_like 'a row that checks the pipeline status'
      end
    end

    # The REST widget hides both `pipeline` and `ci_status` when the user cannot read the
    # pipeline, so this is not the "Could not retrieve the pipeline status" error state.
    context 'when the user cannot read the head pipeline' do
      let(:current_user) { create(:user, :with_namespace) }

      before do
        project.project_feature.update!(builds_access_level: ProjectFeature::PRIVATE)
        create(:ci_pipeline, :success, project: project, ref: merge_request.source_branch,
          sha: merge_request.diff_head_sha, head_pipeline_of: merge_request)
      end

      it_behaves_like 'a row that checks the pipeline status'
    end

    context 'when the target branch changed since the last pipeline' do
      let(:retargeted_message) do
        'You should run a new pipeline, because the target branch has changed for this merge request.'
      end

      context 'when the latest pipeline is a merge request pipeline', :sidekiq_inline do
        let(:merge_request) do
          create(:merge_request, :with_detached_merge_request_pipeline,
            source_project: project, target_project: project)
        end

        before do
          stub_ci_pipeline_yaml_file(YAML.dump({ test: { script: 'test', rules: [{ if: '$CI_MERGE_REQUEST_ID' }] } }))
          merge_request.update_head_pipeline
          merge_request.update_columns(retargeted: true)
        end

        it 'runs a new pipeline from the widget and then shows it', :aggregate_failures do
          old_pipeline = merge_request.head_pipeline

          # Without polling, only the state subscription brings the new head pipeline to the widget.
          wait_for_new_graphql_subscription(/\AgetStateSubscription(EE)?\z/) { visit_merge_request }

          within_testid('pipeline-container') do
            expect(page).to have_testid('retargeted-message', text: retargeted_message)

            click_button 'Run pipeline'

            # The request creates the pipeline inline, and the test server handles one request at a
            # time, so the subscriptions that bring the new pipeline can take longer than the local wait.
            expect(page).to have_testid('pipeline-info-container', wait: 30)
          end

          new_pipeline = merge_request.reload.head_pipeline

          expect(new_pipeline).not_to eq(old_pipeline)
          expect(merge_request).not_to be_retargeted
          within_testid('pipeline-container') do
            expect(page).to have_testid('pipeline-id', text: "##{new_pipeline.id}")
          end
        end
      end

      context 'when the latest pipeline is a branch pipeline' do
        before do
          create(:ci_pipeline, :success, project: project, ref: merge_request.source_branch,
            sha: merge_request.diff_head_sha, head_pipeline_of: merge_request)
          merge_request.update_columns(retargeted: true)
        end

        it 'asks for a new pipeline without a Run pipeline button' do
          visit_merge_request

          within_testid('pipeline-container') do
            expect(page).to have_testid('retargeted-message', text: retargeted_message)
            expect(page).to have_no_button('Run pipeline')
          end
        end
      end
    end
  end

  context 'when the pipeline row uses REST' do
    it_behaves_like 'pipeline row states'

    context 'when a commit was pushed after the last pipeline' do
      let(:merge_request) { merge_request_with_push_without_pipeline }

      # Only the REST row is behind the flag.
      context 'when show_missing_mr_pipeline_state is disabled' do
        before do
          stub_feature_flags(show_missing_mr_pipeline_state: false)
        end

        it_behaves_like 'a row that checks the pipeline status'
      end

      context 'when the user cannot read pipelines' do
        let(:current_user) { create(:user, :with_namespace) }

        before do
          project.project_feature.update!(builds_access_level: ProjectFeature::PRIVATE)
        end

        it_behaves_like 'a row that explains the missing pipeline'
      end

      context 'when a pipeline is being created for the new commit', :clean_gitlab_redis_shared_state do
        before do
          Ci::PipelineCreation::Requests.start_for_ref(project, "refs/heads/#{merge_request.source_branch}")
        end

        it_behaves_like 'a row that checks the pipeline status'
      end
    end

    # The merge check shows the row even though the merge request has no CI.
    context 'when pipelines must succeed and no pipeline counts for the merge request' do
      before do
        project.update!(only_allow_merge_if_pipeline_succeeds: true)
      end

      context 'when the project has no pipelines' do
        it_behaves_like 'a row that explains the missing pipeline'

        context 'when show_missing_mr_pipeline_state is disabled' do
          before do
            stub_feature_flags(show_missing_mr_pipeline_state: false)
          end

          it_behaves_like 'a row that checks the pipeline status'
        end
      end

      context 'when branch pipelines are skipped and only a branch pipeline ran' do
        before do
          project.ci_cd_settings.update!(skip_branch_pipelines_for_mrs: true)
          create(:ci_pipeline, :success, source: :push, project: project, ref: merge_request.source_branch,
            sha: merge_request.diff_head_sha)
          merge_request.update_head_pipeline
        end

        it_behaves_like 'a row that explains the missing pipeline'
      end
    end
  end
end
