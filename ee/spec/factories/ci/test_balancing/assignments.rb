# frozen_string_literal: true

FactoryBot.define do
  factory :ci_test_balancing_assignment, class: 'Ci::TestBalancing::Assignment' do
    project
    pipeline { association(:ci_pipeline, project: project) }
    test_split { association(:ci_test_balancing_test_split, project: project) }
    job_group { association(:ci_test_balancing_job_group, project: project) }
    pipeline_created_at { pipeline.created_at }
    expected_duration { 12.5 }
    node_index { 1 }
  end
end
