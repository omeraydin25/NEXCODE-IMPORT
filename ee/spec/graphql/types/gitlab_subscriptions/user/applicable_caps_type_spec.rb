# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['GitlabSubscriptionUserCreditsUsageApplicableCaps'],
  feature_category: :consumables_cost_management do
  it { expect(described_class.graphql_name).to eq('GitlabSubscriptionUserCreditsUsageApplicableCaps') }

  it { expect(described_class).to require_graphql_authorizations(:read_user) }

  it 'declares read_user as the permission its parent checks for a granular token' do
    directive = described_class.directives.find { |d| d.is_a?(::Directives::Authz::GranularScope) }

    expect(directive.arguments[:parent_authorizes]).to eq(%w[read_user])
  end

  it 'has expected fields' do
    expect(described_class).to have_graphql_fields([:daily])
  end

  it 'resolves daily through the nullable cap usage type' do
    expect(described_class.fields['daily'].type.to_type_signature).to eq('GitlabSubscriptionUserCreditsUsageCapUsage')
  end
end
