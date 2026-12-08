# frozen_string_literal: true

FactoryBot.define do
  factory :ci_job_input, class: 'Ci::JobInput' do
    sequence(:name) { |n| "input_#{n}" }

    value { 'value' }

    job { association(:ci_build, **@overrides.slice(:project).compact) }
    project { job.project }
  end
end
