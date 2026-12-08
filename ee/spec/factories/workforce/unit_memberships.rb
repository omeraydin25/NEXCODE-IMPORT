# frozen_string_literal: true

FactoryBot.define do
  factory :workforce_unit_membership, class: 'Workforce::UnitMembership' do
    association :unit, factory: :workforce_unit, strategy: :create
    hierarchy { unit.hierarchy }
    person { association(:workforce_person, hierarchy: hierarchy, strategy: :create) }
  end
end
