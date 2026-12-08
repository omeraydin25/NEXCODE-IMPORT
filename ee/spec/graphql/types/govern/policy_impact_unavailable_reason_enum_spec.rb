# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['GovernPolicyImpactUnavailableReason'], feature_category: :security_policy_management do
  it 'exposes one value per reason the service returns' do
    expect(described_class.values.transform_values(&:value)).to eq(
      'UNSUPPORTED_RULE_TYPE' => :unsupported_rule_type,
      'MIXED_RULE_TYPES' => :mixed_rule_types,
      'REGO_SCOPE' => :scope_rego,
      'SECURITY_ATTRIBUTE_SCOPE' => :security_attributes,
      'MULTI_DIMENSION_SCOPE' => :combined_inclusions,
      'EMPTY_SCOPE' => :empty_inclusion,
      'VIOLATION_DETAILS_UNAVAILABLE' => :violation_details_unavailable
    )
  end
end
