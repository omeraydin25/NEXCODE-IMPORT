# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['TriageAndRemediationTriggerCreditEstimate'],
  feature_category: :security_testing_configuration do
  it { expect(described_class.graphql_name).to eq('TriageAndRemediationTriggerCreditEstimate') }
  it { expect(described_class).to have_graphql_fields(:trigger_type, :runs, :credits).only }
end
