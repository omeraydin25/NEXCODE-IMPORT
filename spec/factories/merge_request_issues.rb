# frozen_string_literal: true

FactoryBot.define do
  factory :merge_request_issue do
    issue { association(:issue, project: merge_request.target_project) }
    merge_request
  end
end
