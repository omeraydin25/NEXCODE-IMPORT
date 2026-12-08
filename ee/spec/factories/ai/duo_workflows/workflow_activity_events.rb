# frozen_string_literal: true

FactoryBot.define do
  factory :duo_workflows_workflow_activity_event, class: 'Ai::DuoWorkflows::WorkflowActivityEvent' do
    workflow factory: :duo_workflows_workflow
    event { association(:event, project: workflow.project) }
    project { workflow.project }
    link_type { :created }
  end
end
