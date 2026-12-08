# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['PreviewBillableUserChange'], feature_category: :seat_cost_management do
  it { expect(described_class).to include_graphql_fields(:new_billable_user_count, :seats_in_subscription) }

  it 'skips granular token authorization because the parent authorizes', :aggregate_failures do
    directive = described_class.directives.find { |d| d.is_a?(::Directives::Authz::GranularScope) }

    expect(directive.arguments[:skip_reason]).to eq('parent_authorizes')
    expect(directive.arguments[:parent_authorizes]).to eq(%w[read_billable_member])
  end
end
