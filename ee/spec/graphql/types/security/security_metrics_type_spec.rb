# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Types::Security::SecurityMetricsType, feature_category: :vulnerability_management do
  let(:expected_fields) do
    %i[vulnerabilities_per_severity vulnerabilities_over_time
      risk_score vulnerabilities_by_age vulnerabilities_by_identifier
      vulnerability_resolution_funnel mttr_over_time vulnerabilities_resolved_by_source]
  end

  subject { described_class }

  it { is_expected.to have_graphql_fields(expected_fields) }
end
