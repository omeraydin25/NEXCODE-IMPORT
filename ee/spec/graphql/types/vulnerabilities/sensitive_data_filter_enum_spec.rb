# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Types::Vulnerabilities::SensitiveDataFilterEnum, feature_category: :vulnerability_management do
  specify { expect(described_class.graphql_name).to eq('VulnerabilitySensitiveDataFilter') }

  it 'maps each name to its indexed value' do
    expect(described_class.values.transform_values(&:value))
      .to eq('SENSITIVE' => 'true', 'NOT_SENSITIVE' => 'false', 'UNKNOWN' => 'unknown')
  end

  # The filter only matches indexed values, so every one of them needs a value here.
  it 'covers every indexed value, plus unknown' do
    expect(described_class.values.each_value.map(&:value))
      .to match_array([*::Security::Ascp::SecurityContext::DATA_SENSITIVITIES, 'unknown'])
  end
end
