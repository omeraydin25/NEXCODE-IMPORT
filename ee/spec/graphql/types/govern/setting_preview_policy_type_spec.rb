# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Types::Govern::SettingPreviewPolicyType, feature_category: :security_policy_management do
  include GraphqlHelpers

  specify { expect(described_class.graphql_name).to eq('GovernSettingPreviewPolicy') }

  specify do
    expect(described_class).to have_graphql_fields(
      :id, :name, :mode, :state, :expected, :violated, :message, :web_path
    ).only
  end

  it 'resolves the policy ID of the hash, not a global ID' do
    expect(resolve_field(:id, { id: 7, name: 'Policy' })).to eq(7)
  end
end
