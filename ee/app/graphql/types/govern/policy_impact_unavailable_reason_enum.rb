# frozen_string_literal: true

module Types
  module Govern
    class PolicyImpactUnavailableReasonEnum < BaseEnum
      graphql_name 'GovernPolicyImpactUnavailableReason'
      description 'Reason the impact of a policy cannot be analyzed before it is saved.'

      value 'UNSUPPORTED_RULE_TYPE', value: :unsupported_rule_type,
        description: 'Rules are not setting validation rules. Other rule kinds need the policy engine.'
      value 'MIXED_RULE_TYPES', value: :mixed_rule_types,
        description: 'Rules mix several kinds.'
      value 'REGO_SCOPE', value: :scope_rego,
        description: 'Scope is written in Rego.'
      value 'SECURITY_ATTRIBUTE_SCOPE', value: :security_attributes,
        description: 'Scope uses security attributes.'
      value 'MULTI_DIMENSION_SCOPE', value: :combined_inclusions,
        description: 'Scope combines several inclusion dimensions without matching any of them.'
      value 'EMPTY_SCOPE', value: :empty_inclusion,
        description: 'Scope declares an inclusion that names nothing.'
      value 'VIOLATION_DETAILS_UNAVAILABLE', value: :violation_details_unavailable,
        description: 'Policy engine could not derive violation details for the rules.'
    end
  end
end
