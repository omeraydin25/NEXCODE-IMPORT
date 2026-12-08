# frozen_string_literal: true

FactoryBot.define do
  factory :ai_catalog_item_consumer_variable, class: 'Ai::Catalog::ItemConsumerVariable' do
    item_consumer { association(:ai_catalog_item_consumer, :for_flow) }
    sequence(:key) { |n| "FLOW_VARIABLE_#{n}" }
    value { 'secret-value-1' }
    masked { true }

    trait :unmasked do
      masked { false }
      value { 'plain value with spaces' }
    end
  end
end
