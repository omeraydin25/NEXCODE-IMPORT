# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Factory default associations for CI records', feature_category: :tooling do
  it_behaves_like 'factory default associations', [
    FactoryDefaults::Row.new(
      factory: :security_scan, skip: :project, passed: { project: :project }, strategies: %i[create]
    ),
    FactoryDefaults::Row.new(
      factory: :ci_test_balancing_assignment, skip: :project, passed: { project: :project },
      expected: ->(project, _) {
        {
          project: project,
          pipeline: have_attributes(project: project),
          test_split: have_attributes(project: project),
          job_group: have_attributes(project: project)
        }
      },
      strategies: %i[create]
    )
  ]
end
