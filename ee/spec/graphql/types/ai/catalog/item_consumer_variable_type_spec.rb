# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Types::Ai::Catalog::ItemConsumerVariableType, feature_category: :runner_execution do
  include GraphqlHelpers

  it { expect(described_class.graphql_name).to eq('AiCatalogItemConsumerVariable') }

  it 'has the expected fields' do
    expect(described_class).to have_graphql_fields(:id, :key, :masked, :value, :created_at, :updated_at)
  end

  it { expect(described_class).to require_graphql_authorizations(:read_ai_catalog_item_consumer_variable) }

  describe '#value' do
    let(:masked) { build_stubbed(:ai_catalog_item_consumer_variable) }
    let(:unmasked) { build_stubbed(:ai_catalog_item_consumer_variable, :unmasked) }

    def value_for(variable)
      described_class.authorized_new(variable, query_context(user: nil)).value
    end

    before do
      allow(described_class).to receive(:authorized?).and_return(true)
    end

    it 'returns the value of an unmasked variable' do
      expect(value_for(unmasked)).to eq('plain value with spaces')
    end

    it 'returns nil for a masked variable' do
      expect(value_for(masked)).to be_nil
    end
  end
end
