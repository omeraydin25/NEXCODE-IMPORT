# frozen_string_literal: true

require 'spec_helper'

# The badges read GraphQL fields and enum values, so only a real response proves them.
RSpec.describe 'Project pipelines > User sees pipeline badges', :js, feature_category: :continuous_integration do
  let_it_be(:project) { create(:project, :repository) }
  let_it_be(:user) { create(:user, developer_of: project) }
  let_it_be(:sha) { project.commit.id }

  let_it_be(:merge_request) do
    create(:merge_request, source_project: project, source_branch: 'feature', target_branch: 'master')
  end

  # `latest` needs the head commit of the ref.
  let_it_be(:branch_pipeline) do
    create(:ci_pipeline, project: project, ref: 'markdown', sha: project.commit('markdown').id)
  end

  let_it_be(:invalid_pipeline) { create(:ci_pipeline, :invalid, project: project, sha: sha) }

  let_it_be(:stuck_pipeline) do
    create(:ci_pipeline, :pending, project: project, ref: 'feature', sha: sha).tap do |pipeline|
      create(:ci_build, :pending, pipeline: pipeline, ci_stage: create(:ci_stage, pipeline: pipeline, name: 'test'))
    end
  end

  let_it_be(:pipelines_by_badge) do
    schedule = create(:ci_pipeline_schedule, project: project, owner: user)

    {
      'pipeline-url-latest' => branch_pipeline,
      'pipeline-url-branch' => branch_pipeline,
      'pipeline-url-tag' => create(:ci_pipeline, :tag, project: project, ref: 'v1.1.0', sha: sha),
      'pipeline-url-yaml' => invalid_pipeline,
      'pipeline-url-failure' => invalid_pipeline,
      'pipeline-url-stuck' => stuck_pipeline,
      'pipeline-url-autodevops' => create(:ci_pipeline, :auto_devops_source, project: project, sha: sha),
      'pipeline-url-scheduled' =>
        create(:ci_pipeline, project: project, source: :schedule, pipeline_schedule: schedule, sha: sha),
      'pipeline-url-triggered' => create(:ci_pipeline, project: project, source: :trigger, sha: sha),
      'pipeline-api-badge' => create(:ci_pipeline, project: project, source: :api, sha: sha),
      'pipeline-agent-session-badge' => create(:ci_pipeline, project: project, source: :duo_workflow, sha: sha),
      'pipeline-url-detached' => create(:ci_pipeline, :detached_merge_request_pipeline, merge_request: merge_request),
      'pipeline-url-merged-results' =>
        create(:ci_pipeline, :merged_result_pipeline, merge_request: merge_request, sha: sha)
    }
  end

  before do
    sign_in(user)
  end

  it 'shows each badge on the row of its pipeline', :aggregate_failures do
    visit project_pipelines_path(project)

    expect(page).to have_testid('pipeline-table-row', count: pipelines_by_badge.values.uniq.size)

    pipelines_by_badge.each do |badge, pipeline|
      within_testid('pipeline-table-row', text: /##{pipeline.id}\b/) do
        expect(page).to have_testid(badge)
      end
    end
  end
end
