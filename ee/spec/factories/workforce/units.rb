# frozen_string_literal: true

FactoryBot.define do
  factory :workforce_unit, class: 'Workforce::Unit' do
    transient do
      # A unit takes its hierarchy, type and ancestry path from its parent.
      parent { nil }
    end

    # Created, not built, so build(:workforce_unit) still populates the sharding key,
    # which is copied from the hierarchy before validation.
    hierarchy { parent&.hierarchy || association(:workforce_hierarchy, strategy: :create) }
    unit_type { parent&.unit_type || 'supervisory' }
    parent_external_xid { parent&.external_xid }
    sequence(:external_xid) { |n| "org-#{n}" }
    sequence(:name) { |n| "Unit #{n}" }

    # The model does not maintain the path; the sync writes it. Specs get a valid one by default.
    after(:create) do |unit, evaluator|
      unit.update_columns(traversal_ids: (evaluator.parent&.traversal_ids || []) + [unit.id])
    end
  end
end
