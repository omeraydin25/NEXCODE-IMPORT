# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['GitlabSubscriptionHistory'], feature_category: :seat_cost_management do
  include GraphqlHelpers

  it { expect(described_class.graphql_name).to eq('GitlabSubscriptionHistory') }
  it { expect(described_class).to require_graphql_authorizations(:read_gitlab_subscription) }

  it 'checks read_gitlab_subscription on the group or the user for a granular token', :aggregate_failures do
    directives = described_class.directives.select { |d| d.is_a?(::Directives::Authz::GranularScope) }

    expect(directives.map { |d| d.arguments[:permissions] }).to all(eq(%w[read_gitlab_subscription]))
    expect(directives.map { |d| [d.arguments[:boundary], d.arguments[:boundary_type]] })
      .to contain_exactly(%w[namespace group], %w[user user])
  end

  it 'has expected fields' do
    expected_fields = %w[created_at start_date end_date seats seats_in_use max_seats_used change_type]

    expect(described_class).to include_graphql_fields(*expected_fields)
  end
end
