# frozen_string_literal: true

FactoryBot.define do
  factory :security_pipeline_execution_policy_test_run, class: 'Security::ScheduledPipelineExecutionPolicyTestRun' do
    project { security_policy&.security_orchestration_policy_configuration&.project || association(:project) }
    association :security_policy, :pipeline_execution_schedule_policy
    pipeline { association(:ci_pipeline, project: project) }

    state { :running }
  end
end
