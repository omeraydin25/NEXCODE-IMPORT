# frozen_string_literal: true

FactoryBot.define do
  factory :ci_job_runtime_environment, class: 'Ci::JobRuntimeEnvironment' do
    build factory: :ci_build, scheduling_type: :dag
    project_id { build.project_id }
    runtime_environment { association(:ci_runtime_environment, project: build.project) }
  end
end
