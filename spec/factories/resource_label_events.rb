# frozen_string_literal: true

FactoryBot.define do
  factory :resource_label_event do
    action { :add }
    label { association(:label, **{ project: (issue || merge_request)&.project }.compact) }
    user { issuable&.author || association(:user) }

    after(:build) do |event, evaluator|
      next if event.issuable

      event.issue = evaluator.association(:issue, **{ project: event.label.try(:project) }.compact)
    end
  end
end
