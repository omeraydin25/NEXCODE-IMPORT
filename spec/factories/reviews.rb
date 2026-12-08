# frozen_string_literal: true

FactoryBot.define do
  factory :review do
    merge_request
    project { merge_request.target_project }
    author factory: :user
  end
end
