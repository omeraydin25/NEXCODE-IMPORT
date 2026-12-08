# frozen_string_literal: true

FactoryBot.define do
  factory :label_priority do
    project
    label { association(:label, project: project) }
    sequence(:priority)
  end
end
