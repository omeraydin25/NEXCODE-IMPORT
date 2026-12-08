# frozen_string_literal: true

FactoryBot.define do
  factory :duo_workflows_session_capsule, class: 'Ai::DuoWorkflows::SessionCapsule' do
    workflow factory: :duo_workflows_workflow
    namespace { workflow&.namespace || workflow&.project&.project_namespace }
    file { fixture_file_upload('ee/spec/fixtures/ai/duo_workflows/session_capsule.tar', 'application/x-tar') }
    size { file.size }

    trait :expired do
      expire_at { 1.day.ago }
    end
  end
end
