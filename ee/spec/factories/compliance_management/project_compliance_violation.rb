# frozen_string_literal: true

FactoryBot.define do
  factory :project_compliance_violation, class: 'ComplianceManagement::Projects::ComplianceViolation' do
    namespace
    project { association :project, namespace: namespace }
    compliance_control { association :compliance_requirements_control, namespace: namespace }
    audit_event_table_name { :project_audit_events }
    audit_event_id { association(:audit_events_project_audit_event, target_project: project).id }

    status { :detected }

    trait :in_review do
      status { :in_review }
    end

    trait :resolved do
      status { :resolved }
    end

    trait :dismissed do
      status { :dismissed }
    end

    trait :ai_audit_event do
      audit_event_table_name { :ai_audit_events }
      audit_event_id { nil }
      audit_event_cloud_id { SecureRandom.uuid }
      audit_event_created_at { Time.current }
      sequence(:workflow_id)
    end
  end
end
