# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Types::Vulnerabilities::SecurityBoundaryFilterEnum, feature_category: :vulnerability_management do
  specify { expect(described_class.graphql_name).to eq('VulnerabilitySecurityBoundaryFilter') }

  # The filter only matches indexed values, so every one of them needs a value here.
  it 'covers every indexed value, plus unknown' do
    expect(described_class.values.each_value.map(&:value))
      .to match_array([*::Security::Ascp::SecurityContext::SECURITY_BOUNDARIES, 'unknown'])
  end
end
