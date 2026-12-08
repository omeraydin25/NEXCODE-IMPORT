# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Merge request > Pipeline widget > Live updates', :js, :clean_gitlab_redis_cache, feature_category: :continuous_integration do
  include Spec::Support::Helpers::GraphqlSubscriptionHelpers

  let_it_be(:user) { create(:user, :with_namespace) }
  let_it_be(:project) { create(:project, :repository, developers: user) }

  let(:merge_request) { create(:merge_request, source_project: project, target_project: project) }
  let!(:pipeline) do
    create(:ci_pipeline, :running, project: project, ref: merge_request.source_branch,
      sha: merge_request.diff_head_sha, head_pipeline_of: merge_request)
  end

  before do
    # spec_helper turns polling on. Without it, only subscriptions update the widget.
    stub_feature_flags(merge_widget_stop_polling: true)
    sign_in(user)
  end

  shared_examples 'pipeline row live updates' do
    context 'when the pipeline status changes' do
      let!(:build_stage) { create(:ci_stage, pipeline: pipeline, name: 'build', position: 1, status: 'success') }
      let!(:test_stage) { create(:ci_stage, pipeline: pipeline, name: 'test', position: 2, status: 'running') }

      it 'updates the status and the stages in place', :aggregate_failures do
        visit_merge_request_and_wait_for('mrPipelineUpdated')

        within_testid('pipeline-container') do
          expect(page).to have_testid('pipeline-info-container', text: "##{pipeline.id} running")
          expect_stage_icon('test', 'running')
        end

        test_stage.update!(status: :failed)
        pipeline.update!(status: :failed)
        GraphqlTriggers.ci_pipeline_status_updated(pipeline)

        within_testid('pipeline-container') do
          expect(page).to have_testid('pipeline-info-container', text: "##{pipeline.id} failed")
          expect(page).to have_css("a[data-testid='ci-icon'][aria-label='Status: Failed']")
          expect_stage_icon('build', 'success')
          expect_stage_icon('test', 'failed')
        end
      end
    end

    context 'when a new pipeline replaces the head pipeline' do
      it 'shows the new pipeline in place' do
        visit_merge_request_and_wait_for(/\AgetStateSubscription(EE)?\z/)

        within_testid('pipeline-container') do
          expect(page).to have_testid('pipeline-id', text: "##{pipeline.id}")
        end

        new_pipeline = create(:ci_pipeline, :pending, project: project, ref: merge_request.source_branch,
          sha: merge_request.diff_head_sha)
        merge_request.update_head_pipeline

        within_testid('pipeline-container') do
          expect(page).to have_testid('pipeline-id', text: "##{new_pipeline.id}")
        end
      end
    end

    context 'when a pipeline is being created', :clean_gitlab_redis_shared_state do
      it 'shows the creation in progress, then the created pipeline', :aggregate_failures do
        visit_merge_request_and_wait_for('mrPipelineCreationRequestUpdated')

        request = Ci::PipelineCreation::Requests.start_for_merge_request(merge_request)
        GraphqlTriggers.ci_pipeline_creation_requests_updated(merge_request)

        within_testid('pipeline-container') do
          expect(page).to have_testid('pipeline-creation-message', text: 'Creating pipeline...')
        end

        new_pipeline = create(:ci_pipeline, :created, project: project, ref: merge_request.source_branch,
          sha: merge_request.diff_head_sha)
        # Change the head pipeline without the merge status trigger, so that only the
        # creation request can tell the widget about the new pipeline.
        merge_request.update_columns(head_pipeline_id: new_pipeline.id)
        merge_request.expire_etag_cache
        Ci::PipelineCreation::Requests.succeeded(request, new_pipeline.id)
        GraphqlTriggers.ci_pipeline_creation_requests_updated(merge_request)

        within_testid('pipeline-container') do
          expect(page).to have_testid('pipeline-id', text: "##{new_pipeline.id}")
          expect(page).to have_no_testid('pipeline-creation-message')
        end
      end
    end

    def visit_merge_request_and_wait_for(subscription)
      wait_for_new_graphql_subscription(subscription) do
        visit project_merge_request_path(project, merge_request)
      end
    end

    def expect_stage_icon(stage_name, status)
      within_testid('pipeline-mini-graph') do
        within("[aria-label='View Stage: #{stage_name}']") do
          expect(page).to have_testid("status_#{status}_borderless-icon")
        end
      end
    end
  end

  context 'when the pipeline row uses REST' do
    it_behaves_like 'pipeline row live updates'
  end
end
