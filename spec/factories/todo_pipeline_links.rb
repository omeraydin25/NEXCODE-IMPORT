# frozen_string_literal: true

FactoryBot.define do
  factory :todo_pipeline_link, class: 'Todos::PipelineLink' do
    transient do
      pipeline { association(:ci_pipeline, project: todo.project) }
    end

    todo { association(:todo, :build_failed) }
    project { todo.project }
    pipeline_id { pipeline.id }
  end
end
