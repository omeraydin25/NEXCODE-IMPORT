# frozen_string_literal: true

FactoryBot.define do
  factory :ci_runner_manager_build, class: 'Ci::RunnerManagerBuild', aliases: [:ci_runner_machine_build] do
    build factory: :ci_build, scheduling_type: :dag
    runner_manager factory: :ci_runner_manager
  end
end
