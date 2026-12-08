# frozen_string_literal: true

FactoryBot.define do
  factory :dependency_firewall_enforcement_period, class: 'Security::DependencyFirewallEnforcementPeriod' do
    namespace_id { association(:group).id }
    state { :enforcing }
    started_at { Time.current }

    trait :monitoring do
      state { :monitoring }
      reason { :toggle_off }
    end
  end
end
