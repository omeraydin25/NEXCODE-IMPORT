# frozen_string_literal: true

module Types
  module Security
    class DependencyFirewallRuleTypeEnum < BaseEnum
      graphql_name 'DependencyFirewallRuleType'
      description 'Type of a dependency firewall policy rule.'

      DESCRIPTIONS = {
        'license' => 'Rule matching on package licenses.',
        'malicious' => 'Rule matching on packages flagged as malicious.',
        'age' => 'Rule matching on how recently a package version was released.',
        'risk_severity' => 'Rule matching on vulnerability counts per severity level.',
        'package_version' => 'Rule matching on a package name and a version: exact, wildcard, or range.'
      }.freeze

      # Rule types that are still behind a feature flag.
      EXPERIMENTS = { 'age' => { milestone: '19.7' } }.freeze

      # Derived from the model enum since that is the source of truth
      ::Security::DependencyFirewallPolicyRule.types.each_key do |type|
        value type.upcase, value: type,
          description: DESCRIPTIONS.fetch(type),
          **{ experiment: EXPERIMENTS[type]&.dup }.compact
      end
    end
  end
end
