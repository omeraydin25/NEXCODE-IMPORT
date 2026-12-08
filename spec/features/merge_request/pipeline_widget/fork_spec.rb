# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Merge request > Pipeline widget > Fork merge request', :js, :clean_gitlab_redis_cache, feature_category: :continuous_integration do
  include ProjectForksHelper

  let_it_be(:user) { create(:user, :with_namespace) }
  let_it_be(:parent_project) { create(:project, :public, :repository, developers: user) }
  let_it_be(:forked_project) { fork_project(parent_project, user, repository: true) }

  before do
    sign_in(user)
  end

  shared_examples 'fork pipeline row' do
    context 'when the merge request is open' do
      let_it_be_with_reload(:merge_request) do
        create(:merge_request, source_project: forked_project, source_branch: 'feature',
          target_project: parent_project, target_branch: 'master')
      end

      let_it_be(:pipeline) do
        create(:ci_pipeline, :success, project: forked_project, ref: 'feature',
          sha: merge_request.diff_head_sha, head_pipeline_of: merge_request)
      end

      it 'links the fork pipeline and the fork branch with its namespace', :aggregate_failures do
        visit project_merge_request_path(parent_project, merge_request)

        within_testid('pipeline-container') do
          expect(page).to have_link("##{pipeline.id}", href: project_pipeline_path(forked_project, pipeline))

          within_testid('pipeline-details-container') do
            expect(page).to have_text("on #{forked_project.namespace.full_path}:feature")
            expect(page).to have_link(forked_project.namespace.full_path, href: project_path(forked_project))
            expect(page).to have_link('feature', href: project_tree_path(forked_project, 'feature'))
          end
        end
      end
    end

    context 'when the merge request is merged' do
      let_it_be(:merge_commit_sha) { parent_project.commit('master').sha }

      let_it_be_with_reload(:merge_request) do
        create(:merge_request, :merged, source_project: forked_project, source_branch: 'feature',
          target_project: parent_project, target_branch: 'master', merge_commit_sha: merge_commit_sha)
      end

      let_it_be(:merge_pipeline) do
        create(:ci_pipeline, :success, project: parent_project, ref: 'master', sha: merge_commit_sha)
      end

      before_all do
        create(:ci_pipeline, :success, project: forked_project, ref: 'master', sha: merge_commit_sha)
      end

      it 'shows the target project pipeline for the merge commit, not the fork pipeline', :aggregate_failures do
        visit project_merge_request_path(parent_project, merge_request)

        within_testid('merged-pipeline-container') do
          expect(page).to have_link("##{merge_pipeline.id}",
            href: project_pipeline_path(parent_project, merge_pipeline))
          expect(page).to have_testid('pipeline-details-container', text: 'on master')
        end
      end
    end
  end

  context 'when the pipeline row uses REST' do
    it_behaves_like 'fork pipeline row'
  end
end
