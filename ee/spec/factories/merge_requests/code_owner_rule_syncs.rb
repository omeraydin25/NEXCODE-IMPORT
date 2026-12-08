# frozen_string_literal: true

FactoryBot.define do
  factory :merge_requests_code_owner_rule_sync, class: 'MergeRequests::CodeOwnerRuleSync' do
    association :merge_request
    project_id { merge_request.target_project_id }

    trait :synced do
      merge_request_diff_id { merge_request.merge_request_diff.id }
    end
  end
end
