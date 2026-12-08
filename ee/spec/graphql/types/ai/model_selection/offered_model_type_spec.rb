# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['AiModelSelectionOfferedModel'], feature_category: :"self-hosted_models" do
  include GraphqlHelpers

  it 'has specific fields' do
    expected_fields = %w[ref name model_provider model_description cost_indicator requires_paid_credits effort_levels]

    expect(described_class).to include_graphql_fields(*expected_fields)
  end

  describe '#effort_levels' do
    let_it_be(:user) { create(:user) }

    def resolve_levels(object)
      resolve_field(:effort_levels, object, current_user: user)
    end

    it 'returns the levels when the flag is enabled' do
      expect(resolve_levels({ ref: 'm1', name: 'M1', effort_levels: %w[low high] })).to eq(%w[low high])
    end

    it 'returns an empty list when the object has no effort_levels key, such as a self-hosted model' do
      expect(resolve_levels({ ref: 'm1', name: 'M1' })).to eq([])
    end

    context 'when the flag is disabled' do
      before do
        stub_feature_flags(duo_chat_effort_selection: false)
      end

      it 'returns an empty list' do
        expect(resolve_levels({ ref: 'm1', name: 'M1', effort_levels: %w[low high] })).to eq([])
      end
    end
  end
end
