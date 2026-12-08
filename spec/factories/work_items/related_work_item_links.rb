# frozen_string_literal: true

FactoryBot.define do
  factory :work_item_link, class: 'WorkItems::RelatedWorkItemLink' do
    source factory: :work_item
    target { association(:work_item, **{ project: source&.project }.compact) }
  end
end
