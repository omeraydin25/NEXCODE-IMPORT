# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Merge request > User merges only if pipeline succeeds', :js, feature_category: :code_review_workflow do
  let(:merge_request) { create(:merge_request_with_diffs) }
  let(:project)       { merge_request.target_project }

  before do
    project.add_maintainer(merge_request.author)
    sign_in(merge_request.author)
  end

  context 'when project has CI enabled' do
    let!(:pipeline) do
      create(
        :ci_pipeline,
        project: project,
        sha: merge_request.diff_head_sha,
        ref: merge_request.source_branch,
        status: status,
        head_pipeline_of: merge_request
      )
    end

    context 'when merge requests can only be merged if the pipeline succeeds' do
      before do
        project.update_attribute(:only_allow_merge_if_pipeline_succeeds, true)
      end

      context 'when CI is running', :sidekiq_inline do
        let(:status) { :running }

        context 'when auto-merge is set' do
          before do
            visit project_merge_request_path(project, merge_request)

            wait_for_requests

            click_button('Set to auto-merge')
            wait_for_requests
          end

          context 'when CI passes' do
            before do
              pipeline.set_status('success')
              wait_for_requests
              page.refresh
            end

            it 'the MR gets merged' do
              expect(page).to have_content("Pipeline ##{pipeline.id} passed")

              wait_for_requests

              expect(page).to have_content('Merged by')
            end
          end

          context 'when CI fails' do
            before do
              pipeline.set_status('failed')
            end

            it 'MR is blocked' do
              expect(page).to have_content("Pipeline ##{pipeline.id} failed")

              wait_for_requests

              page.within('.mr-state-widget') do
                expect(page).to have_content('Merge blocked')
              end
            end
          end

          context 'when CI is canceled' do
            before do
              pipeline.set_status('canceled')
            end

            it 'MR is blocked' do
              expect(page).to have_content("Pipeline ##{pipeline.id} canceled")

              wait_for_requests

              page.within('.mr-state-widget') do
                expect(page).to have_content('Merge blocked')
              end
            end
          end
        end
      end
    end

    context 'when merge requests can be merged when the build failed' do
      before do
        project.update_attribute(:only_allow_merge_if_pipeline_succeeds, false)
      end

      context 'when CI is running', :sidekiq_inline do
        let(:status) { :running }

        context 'when auto-merge is set' do
          before do
            visit project_merge_request_path(project, merge_request)

            wait_for_requests

            click_button('Set to auto-merge')
            wait_for_requests
          end

          context 'when CI passes' do
            before do
              pipeline.set_status('success')
              wait_for_requests
              page.refresh
            end

            it 'the MR gets merged' do
              expect(page).to have_content("Pipeline ##{pipeline.id} passed")

              wait_for_requests

              expect(page).to have_content('Merged by')
            end
          end

          context 'when CI fails' do
            before do
              pipeline.set_status('failed')
            end

            it 'MR remains set to auto-merge' do
              expect(page).to have_content("Pipeline ##{pipeline.id} failed")

              wait_for_requests

              page.within('.mr-state-widget') do
                expect(page).to have_content('to be merged automatically')
              end
            end
          end

          context 'when CI is canceled' do
            before do
              pipeline.set_status('canceled')
            end

            it 'MR remains set to auto-merge' do
              expect(page).to have_content("Pipeline ##{pipeline.id} canceled")

              wait_for_requests

              page.within('.mr-state-widget') do
                expect(page).to have_content('to be merged automatically')
              end
            end
          end
        end
      end
    end
  end
end
