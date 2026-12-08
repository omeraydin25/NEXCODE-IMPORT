# frozen_string_literal: true

FactoryBot.define do
  factory :security_pipeline_execution_project_schedule, class: 'Security::PipelineExecutionProjectSchedule' do
    project { security_policy&.security_orchestration_policy_configuration&.project || association(:project) }
    association :security_policy, :pipeline_execution_schedule_policy

    time_window_seconds { 4.hours.to_i }
    cron { "* 8 * * *" }
    cron_timezone { "UTC" }
  end
end
