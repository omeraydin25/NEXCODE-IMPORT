# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['UsersQueuedForRolePromotion'], feature_category: :seat_cost_management do
  it { expect(described_class.graphql_name).to eq('UsersQueuedForRolePromotion') }

  it 'checks read_member_approval on the instance for a granular token', :aggregate_failures do
    directive = described_class.directives.find { |d| d.is_a?(::Directives::Authz::GranularScope) }

    expect(directive.arguments[:permissions]).to eq(%w[read_member_approval])
    expect(directive.arguments[:boundary_type]).to eq('instance')
    expect(directive.arguments[:assignable_when]).to eq(%w[admin self_managed])
  end

  it 'includes the specific fields' do
    expected_fields = %w[
      user
      newAccessLevel
    ]

    expect(described_class).to include_graphql_fields(*expected_fields)
  end

  describe 'user field' do
    subject { described_class.fields['user'] }

    it { is_expected.to have_graphql_type(::Types::UserType) }
  end

  describe 'newAccessLevel field' do
    subject { described_class.fields['newAccessLevel'] }

    it { is_expected.to have_graphql_type(::Types::AccessLevelType) }
  end
end
