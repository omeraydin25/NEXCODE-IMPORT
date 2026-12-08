# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Factory default associations for CI records', feature_category: :tooling do
  row = FactoryDefaults::Row

  it_behaves_like 'factory default associations', [
    *%i[
      ci_build ci_stage ci_job_artifact ci_workload generic_commit_status ci_running_build managed_resource
    ].map do |factory|
      row.new(factory: factory, skip: :project, passed: { project: :project }, strategies: %i[create])
    end,
    *{
      ci_build_report_result: :build,
      ci_pipeline_metadata: :pipeline,
      ci_daily_build_group_report_result: :last_pipeline
    }.map do |factory, association|
      row.new(
        factory: factory, skip: :project, passed: { project: :project },
        expected: ->(project, _) { { project: project, association => an_object_having_attributes(project: project) } },
        strategies: %i[create]
      )
    end,
    row.new(
      factory: :ci_pending_build, skip: :project, passed: { project: :project },
      expected: ->(project, _) { { project: project, build: an_object_having_attributes(project: project) } },
      strategies: %i[create]
    )
  ]
end
