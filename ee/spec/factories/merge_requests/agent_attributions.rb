# frozen_string_literal: true

FactoryBot.define do
  factory :merge_request_agent_attribution, class: 'MergeRequests::AgentAttribution' do
    merge_request
    project { merge_request.target_project }
    agent factory: [:user, :service_account]
  end
end
