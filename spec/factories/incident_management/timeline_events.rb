# frozen_string_literal: true

FactoryBot.define do
  factory :incident_management_timeline_event, class: 'IncidentManagement::TimelineEvent' do
    association :project
    association :author, factory: :user
    incident { association(:incident, project: project) }
    promoted_from_note { association(:note, project: incident.project, noteable: incident) }
    occurred_at { Time.current }
    note { 'timeline created' }
    note_html { '<strong>timeline created</strong>' }
    action { 'comment' }
    editable
  end

  trait :editable do
    editable { true }
  end

  trait :non_editable do
    editable { false }
  end
end
