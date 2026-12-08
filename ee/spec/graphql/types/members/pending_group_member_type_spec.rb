# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['PendingGroupMember'], feature_category: :user_management do
  it { expect(described_class.graphql_name).to eq('PendingGroupMember') }

  it { expect(described_class).to require_graphql_authorizations(:read_group_member_invite) }

  it 'requires read_pending_member on the group from a granular token', :aggregate_failures do
    directive = described_class.directives.find { |d| d.is_a?(::Directives::Authz::GranularScope) }

    expect(directive.arguments[:permissions]).to eq(%w[read_pending_member])
    expect(directive.arguments[:boundary_type]).to eq('group')
  end

  it 'has the expected fields' do
    expect(described_class).to have_graphql_fields(:name, :username, :email, :web_url, :avatar_url, :approved,
      :invited).at_least
  end
end
