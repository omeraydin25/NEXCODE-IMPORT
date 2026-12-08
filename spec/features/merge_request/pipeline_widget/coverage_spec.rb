# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Merge request > Pipeline widget > Coverage', :js, :clean_gitlab_redis_cache, feature_category: :code_testing do
  using RSpec::Parameterized::TableSyntax

  let_it_be(:user) { create(:user, :with_namespace) }
  let_it_be(:project) { create(:project, :repository, developers: user) }
  let_it_be_with_reload(:merge_request) { create(:merge_request, source_project: project, target_project: project) }

  let_it_be(:pipeline) do
    create(:ci_pipeline, :success, project: project, ref: merge_request.source_branch,
      sha: merge_request.diff_head_sha, head_pipeline_of: merge_request)
  end

  let_it_be(:rspec_job) { create(:ci_build, :success, name: 'rspec', coverage: 80.5, pipeline: pipeline) }
  let_it_be(:jest_job) { create(:ci_build, :success, name: 'jest', coverage: 90.5, pipeline: pipeline) }
  let_it_be(:lint_job) { create(:ci_build, :success, name: 'lint', pipeline: pipeline) }

  before do
    sign_in(user)
  end

  context 'when the pipeline row uses REST' do
    it 'shows the average coverage and lists the jobs in a tooltip', :aggregate_failures do
      visit_merge_request

      within_testid('pipeline-coverage') do
        expect(page).to have_text('Test coverage 85.50% from 2 jobs')
        # The target branch has no pipeline to compare with.
        expect(page).to have_no_testid('pipeline-coverage-delta')

        find_by_testid('question-o-icon').hover
      end

      within('.gl-tooltip') do
        expect(page).to have_text(
          'Test coverage value for this pipeline was calculated by averaging the resulting coverage values of 2 jobs.'
        )
        expect(page).to have_text('rspec (80.5%)')
        expect(page).to have_text('jest (90.5%)')
        expect(page).to have_no_text('lint')
      end
    end

    context 'with a target branch pipeline' do
      where(:base_coverage, :delta, :color, :tooltip) do
        80.0 | '(5.50%)'  | '.gl-text-success' | 'This change will increase the overall test coverage if merged.'
        90.0 | '(-4.50%)' | '.gl-text-danger'  | 'This change will decrease the overall test coverage if merged.'
        85.5 | '(0.00%)'  | ':not(.gl-text-success):not(.gl-text-danger)' |
          'This change will not change the overall test coverage if merged.'
      end

      with_them do
        before do
          base_pipeline = create(:ci_pipeline, :success, project: project, ref: merge_request.target_branch,
            sha: merge_request.diff_base_sha)
          create(:ci_build, :success, name: 'rspec', coverage: base_coverage, pipeline: base_pipeline)
        end

        it 'shows the coverage delta and explains it', :aggregate_failures do
          visit_merge_request

          within_testid('pipeline-coverage') do
            find("[data-testid='pipeline-coverage-delta']#{color}", text: delta).hover
          end

          expect(page).to have_css('.gl-tooltip', text: tooltip)
        end
      end
    end
  end

  def visit_merge_request
    visit project_merge_request_path(project, merge_request)
  end
end
