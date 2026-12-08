# frozen_string_literal: true

FactoryBot.define do
  factory :ci_pipeline_metadata, class: 'Ci::PipelineMetadata' do
    name { 'Pipeline name' }

    project
    pipeline { association(:ci_pipeline, project: project) }
  end
end
