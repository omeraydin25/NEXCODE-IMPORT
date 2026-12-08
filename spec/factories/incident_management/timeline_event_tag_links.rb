# frozen_string_literal: true

FactoryBot.define do
  factory :incident_management_timeline_event_tag_link, class: 'IncidentManagement::TimelineEventTagLink' do
    timeline_event_tag { association(:incident_management_timeline_event_tag, project: timeline_event.project) }
    association :timeline_event, factory: :incident_management_timeline_event
    project { timeline_event.project }
  end
end
