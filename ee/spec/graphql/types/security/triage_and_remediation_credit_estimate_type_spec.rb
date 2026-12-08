# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['TriageAndRemediationCreditEstimate'],
  feature_category: :security_testing_configuration do
  it { expect(described_class.graphql_name).to eq('TriageAndRemediationCreditEstimate') }
  it { expect(described_class).to have_graphql_fields(:triggers, :window_days, :sampled).only }

  it 'skips granular token authorization because the parent authorizes', :aggregate_failures do
    directive = described_class.directives.find { |d| d.is_a?(::Directives::Authz::GranularScope) }

    expect(directive.arguments[:skip_reason]).to eq('parent_authorizes')
    expect(directive.arguments[:parent_authorizes]).to eq(%w[read_security_scan_profiles])
  end
end
