# frozen_string_literal: true

FactoryBot.define do
  factory :ci_job_definition_instance, class: 'Ci::JobDefinitionInstance' do
    project factory: :project
    job { association(:ci_build, project: project) }
    job_definition { association(:ci_job_definition, project: project) }
  end
end
