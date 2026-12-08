# frozen_string_literal: true

FactoryBot.define do
  factory :issue_user_mention do
    association :issue
    note { association(:note, noteable: issue, project: issue.project) }
  end
end
