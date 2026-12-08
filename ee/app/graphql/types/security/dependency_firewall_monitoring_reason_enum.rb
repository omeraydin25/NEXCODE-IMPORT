# frozen_string_literal: true

module Types
  module Security
    class DependencyFirewallMonitoringReasonEnum < BaseEnum
      graphql_name 'DependencyFirewallMonitoringReason'
      description 'Why the dependency firewall of a top-level group is monitoring instead of enforcing.'

      DESCRIPTIONS = {
        'toggle_off' => 'Setting was turned off.',
        'trial_ended' => 'Trial ended.',
        'credits_exhausted' => 'Credits were used up.'
      }.freeze

      ::Security::DependencyFirewallEnforcementPeriod.reasons.each_key do |reason|
        value reason.upcase, value: reason, description: DESCRIPTIONS.fetch(reason)
      end
    end
  end
end
