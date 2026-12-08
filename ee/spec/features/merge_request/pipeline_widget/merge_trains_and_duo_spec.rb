# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Merge request > Pipeline widget > Merge trains and Duo actions', :js, :clean_gitlab_redis_cache, feature_category: :continuous_integration do
  let_it_be(:user) { create(:user, :with_namespace) }
  let_it_be_with_reload(:project) { create(:project, :repository, maintainers: user) }

  before do
    sign_in(user)
  end

  shared_examples 'merge train and Duo pipeline row' do
    context 'with merge trains enabled' do
      before do
        stub_licensed_features(merge_pipelines: true, merge_trains: true)
        project.update!(merge_pipelines_enabled: true, merge_trains_enabled: true)
      end

      context 'with a merge train pipeline' do
        let(:merge_request) do
          create(:merge_request, :with_pending_merge_train_pipeline, source_project: project,
            merge_sha: project.commit.sha)
        end

        let(:pipeline) { merge_request.all_pipelines.first }

        before do
          merge_request.update_head_pipeline
        end

        it 'names the pipeline as a merge train pipeline and explains it', :aggregate_failures do
          visit project_merge_request_path(project, merge_request)

          within_testid('pipeline-container') do
            expect(page).to have_testid('pipeline-info-container', text: "Merge train pipeline ##{pipeline.id} pending")

            click_button 'What is a merge train pipeline?'
          end

          within('.gl-popover') do
            expect(page).to have_text('What is a merge train pipeline?')
            expect(page).to have_text(
              'Merge train pipeline runs on the contents of the merge request combined with the contents of all ' \
                'other merge requests queued for merging into the target branch.'
            )
          end
        end
      end

      describe 'merge train position indicator' do
        let_it_be_with_reload(:first_merge_request) do
          create(:merge_request, :on_train, :with_merge_request_pipeline, source_project: project,
            source_branch: 'feature', target_branch: 'master', train_creator: user)
        end

        before do
          first_merge_request.update_head_pipeline
        end

        it 'shows that the merge request is first in the queue' do
          visit project_merge_request_path(project, first_merge_request)

          within_testid('pipeline-container') do
            expect(page).to have_text('A new merge train has started and this merge request is first in the queue.')
            expect(page).to have_link('View merge train.', href: project_merge_trains_path(project))
          end
        end

        context 'when another merge request is ahead in the train' do
          let(:second_merge_request) do
            create(:merge_request, :on_train, :with_merge_request_pipeline, source_project: project,
              source_branch: 'markdown', target_branch: 'master', train_creator: user)
          end

          before do
            second_merge_request.update_head_pipeline
          end

          it 'shows the position in the queue' do
            visit project_merge_request_path(project, second_merge_request)

            within_testid('pipeline-container') do
              expect(page).to have_text('This merge request is #2 of 2 in queue.')
            end
          end
        end
      end
    end

    describe 'Duo actions on a failed pipeline' do
      include Ai::Catalog::TestHelpers

      let_it_be(:group) { create(:group) }
      let_it_be(:duo_project) do
        create(:project, :repository, group: group, developers: user).tap do |project|
          project.project_setting.update!(duo_features_enabled: true, duo_remote_flows_enabled: true,
            duo_foundational_flows_enabled: true, duo_dependency_bump_breaking_changes_enabled: true)
        end
      end

      let_it_be(:branch) { 'dependency-management/bump-rails' }
      let_it_be(:dependency_bot) do
        create(:user, :service_account, name: DependencyManagement::ProvisionServiceAccountService::SERVICE_ACCOUNT_NAME)
      end

      let_it_be_with_reload(:merge_request) do
        duo_project.repository.add_branch(user, branch, 'feature')

        create(:merge_request, source_project: duo_project, target_project: duo_project, source_branch: branch,
          target_branch: 'master', author: dependency_bot)
      end

      before_all do
        fix_pipeline_flow = create(:ai_catalog_item, :with_foundational_flow_reference,
          organization: duo_project.organization)
        create(:ai_catalog_item_consumer, project: duo_project, item: fix_pipeline_flow)

        dependency_bump_flow = create(:ai_catalog_item, :with_foundational_flow_reference,
          foundational_flow_reference: 'resolve_dependency_bump/v1', organization: duo_project.organization)
        create(:ai_catalog_enabled_foundational_flow, :for_project, project: duo_project,
          catalog_item: dependency_bump_flow)
        create(:ai_catalog_item_consumer, project: duo_project, item: dependency_bump_flow)

        create(:ci_pipeline, :failed, project: duo_project, ref: branch, sha: merge_request.diff_head_sha,
          head_pipeline_of: merge_request)
      end

      before do
        enable_ai_catalog
        # The resolve dependency bump flow is Ultimate only.
        stub_licensed_features(ai_workflows: true, ai_catalog: true, ai_features: true)
        stub_ability(user, duo_project, create_duo_workflow_for_ci: true)
      end

      it 'offers to fix the pipeline and to resolve the dependency bump with Duo', :aggregate_failures do
        visit project_merge_request_path(duo_project, merge_request)

        within_testid('pipeline-container') do
          expect(page).to have_button('Fix pipeline with Duo')
          expect(page).to have_button('Resolve breaking changes with Duo')
        end
      end
    end
  end

  context 'when the pipeline row uses REST' do
    it_behaves_like 'merge train and Duo pipeline row'
  end
end
