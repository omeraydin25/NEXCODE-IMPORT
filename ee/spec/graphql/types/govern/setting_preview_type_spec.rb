# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Types::Govern::SettingPreviewType, feature_category: :security_policy_management do
  specify { expect(described_class.graphql_name).to eq('GovernSettingPreview') }

  specify do
    expect(described_class).to have_graphql_fields(
      :path, :state, :expected, :actual, :violated, :messages, :overlapped, :policies
    ).only
  end
end
