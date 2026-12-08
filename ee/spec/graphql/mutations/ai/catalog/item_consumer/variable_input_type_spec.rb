# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Mutations::Ai::Catalog::ItemConsumer::VariableInputType, feature_category: :ai_catalog_curation do
  it { expect(described_class.graphql_name).to eq('AiCatalogItemConsumerVariableInput') }

  it 'has the expected arguments' do
    expect(described_class.arguments.keys).to match_array(%w[destroy id key masked value])
  end

  it 'makes every argument optional, so one input can create, update or delete a variable' do
    expect(described_class.arguments.values.map(&:type)).to all(satisfy { |type| !type.non_null? })
  end

  it 'takes the variable id as an AiCatalogItemConsumerVariable global ID' do
    expect(described_class.arguments['id'].type.to_type_signature)
      .to eq('AiCatalogItemConsumerVariableID')
  end

  describe 'argument validation' do
    include GraphqlHelpers

    def validation_error(argument, value)
      GraphQL::Schema::Validator.validate!(
        described_class.arguments[argument].validators, nil, query_context(user: nil), value
      )
      nil
    rescue GraphQL::Schema::Validator::ValidationFailedError => e
      e.message
    end

    it 'rejects a null key' do
      expect(validation_error('key', nil)).to include("can't be null")
    end

    it 'rejects a key longer than 255 characters' do
      expect(validation_error('key', 'A' * 256)).to include('too long')
    end

    it 'accepts a key of 255 characters' do
      expect(validation_error('key', 'A' * 255)).to be_nil
    end

    it 'rejects a null masked' do
      expect(validation_error('masked', nil)).to include("can't be null")
    end

    it 'rejects a null value, which would differ from omitting it' do
      expect(validation_error('value', nil)).to include("can't be null")
    end
  end
end
