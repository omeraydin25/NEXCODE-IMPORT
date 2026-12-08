# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Types::Security::ScanProfiles::BusinessLogicConfigurationType, feature_category: :security_testing_configuration do
  it { expect(described_class.graphql_name).to eq('BusinessLogicConfiguration') }

  it 'exposes the expected fields' do
    expect(described_class).to have_graphql_fields(:post_review_threads)
  end
end
