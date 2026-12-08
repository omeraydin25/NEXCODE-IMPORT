# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Merge request > Pipeline widget > Post-merge pipeline', :js, :clean_gitlab_redis_cache, feature_category: :continuous_integration do
  using RSpec::Parameterized::TableSyntax
  include Spec::Support::Helpers::GraphqlSubscriptionHelpers

  let_it_be(:user) { create(:user, :with_namespace) }
  let_it_be(:project) { create(:project, :repository, developers: user) }

  let_it_be(:merge_commit_sha) { project.commit('master').sha }
  let_it_be(:squash_commit_sha) { project.commit('master~1').sha }
  let_it_be(:fast_forward_sha) { project.commit('master~2').sha }

  let(:merge_request) do
    create(:merge_request, :merged, source_project: project, source_branch: 'feature', target_project: project,
      target_branch: 'master', **merge_attributes)
  end

  let(:merge_attributes) { { merge_commit_sha: merge_commit_sha } }

  before do
    # spec_helper turns polling on. Without it, only subscriptions update the widget.
    stub_feature_flags(merge_widget_stop_polling: true)
    sign_in(user)
  end

  shared_examples 'post-merge pipeline row' do
    describe 'the pipeline on the merged commit' do
      # MergeService records merged_commit_sha. Merge requests merged before that column existed
      # fall back to merge_commit_sha, then squash_commit_sha.
      where(:recorded_shas, :merge_attributes, :merged_sha) do
        'merged and merge commit SHAs' |
          { merged_commit_sha: ref(:fast_forward_sha), merge_commit_sha: ref(:merge_commit_sha) } |
          ref(:fast_forward_sha)
        'only the merged commit SHA' | { merged_commit_sha: ref(:fast_forward_sha) } | ref(:fast_forward_sha)
        'merge and squash commit SHAs' |
          { merge_commit_sha: ref(:merge_commit_sha), squash_commit_sha: ref(:squash_commit_sha) } |
          ref(:merge_commit_sha)
        'only the squash commit SHA' | { squash_commit_sha: ref(:squash_commit_sha) } | ref(:squash_commit_sha)
      end

      with_them do
        let!(:merge_pipeline) do
          create(:ci_pipeline, :success, project: project, ref: merge_request.target_branch, sha: merged_sha)
        end

        # A pipeline on each other recorded SHA proves which one wins.
        before do
          (merge_attributes.values - [merged_sha]).each do |sha|
            create(:ci_pipeline, :success, project: project, ref: merge_request.target_branch, sha: sha)
          end
        end

        it 'shows the target branch pipeline for that commit, with the branch as text', :aggregate_failures do
          visit_merge_request

          within_testid('merged-pipeline-container') do
            expect(page).to have_testid('pipeline-info-container', text: "Pipeline ##{merge_pipeline.id} passed")
            expect(page).to have_link("##{merge_pipeline.id}", href: project_pipeline_path(project, merge_pipeline))
            expect(page).to have_testid('pipeline-details-container',
              text: "on #{merge_request.target_branch}")
            expect(page).to have_no_link(merge_request.target_branch)
          end
        end
      end
    end

    context 'when the merge did not record a merged commit' do
      let(:merge_attributes) { {} }
      let!(:merge_pipeline) do
        create(:ci_pipeline, :success, project: project, ref: 'master', sha: merge_request.diff_head_sha)
      end

      it 'shows the target branch pipeline for the source branch head' do
        visit_merge_request

        within_testid('merged-pipeline-container') do
          expect(page).to have_testid('pipeline-id', text: "##{merge_pipeline.id}")
        end
      end
    end

    context 'with a scheduled pipeline on the merged commit' do
      context 'when an older push pipeline ran on the same commit' do
        let!(:push_pipeline) do
          create(:ci_pipeline, :success, source: :push, project: project, ref: 'master', sha: merge_commit_sha)
        end

        let!(:scheduled_pipeline) do
          create(:ci_pipeline, :success, source: :schedule, project: project, ref: 'master', sha: merge_commit_sha)
        end

        it 'shows the push pipeline, not the newer scheduled one' do
          visit_merge_request

          within_testid('merged-pipeline-container') do
            expect(page).to have_testid('pipeline-id', text: "##{push_pipeline.id}")
          end
        end
      end

      context 'when only a scheduled pipeline ran on the commit' do
        before do
          create(:ci_pipeline, :success, source: :schedule, project: project, ref: 'master', sha: merge_commit_sha)
        end

        it 'shows no post-merge pipeline' do
          visit_merge_request

          expect(page).to have_text('Merged by')
          expect(page).to have_no_testid('merged-pipeline-container')
        end
      end
    end

    context 'when the post-merge pipeline status changes' do
      let!(:merge_pipeline) do
        create(:ci_pipeline, :running, project: project, ref: 'master', sha: merge_commit_sha)
      end

      it 'updates the status in place' do
        wait_for_new_graphql_subscription('mrPipelineUpdated') { visit_merge_request }

        within_testid('merged-pipeline-container') do
          expect(page).to have_testid('pipeline-info-container', text: "##{merge_pipeline.id} running")
        end

        merge_pipeline.update!(status: :success)
        GraphqlTriggers.ci_pipeline_status_updated(merge_pipeline)

        within_testid('merged-pipeline-container') do
          expect(page).to have_testid('pipeline-info-container', text: "##{merge_pipeline.id} passed")
        end
      end
    end

    def visit_merge_request
      visit project_merge_request_path(project, merge_request)
    end
  end

  context 'when the pipeline row uses REST' do
    it_behaves_like 'post-merge pipeline row'
  end
end
