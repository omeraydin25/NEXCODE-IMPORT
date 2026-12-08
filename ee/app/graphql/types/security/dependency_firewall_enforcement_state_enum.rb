# frozen_string_literal: true

module Types
  module Security
    class DependencyFirewallEnforcementStateEnum < BaseEnum
      graphql_name 'DependencyFirewallEnforcementState'
      description 'What the dependency firewall does for a top-level group.'

      DESCRIPTIONS = {
        'enforcing' => 'Dependency firewall enforces its rules.',
        'monitoring' => 'Dependency firewall does not enforce its rules.'
      }.freeze

      ::Security::DependencyFirewallEnforcementPeriod.states.each_key do |state|
        value state.upcase, value: state, description: DESCRIPTIONS.fetch(state)
      end
    end
  end
end
