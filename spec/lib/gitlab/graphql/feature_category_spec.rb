# frozen_string_literal: true

require 'fast_spec_helper'

RSpec.describe Gitlab::Graphql::FeatureCategory, feature_category: :api do
  let(:parent_class) { Class.new { extend Gitlab::Graphql::FeatureCategory } }
  let(:child_class) { Class.new(parent_class) }

  describe '.feature_category' do
    it 'returns nil when no category is declared' do
      expect(parent_class.feature_category).to be_nil
    end

    it 'returns the declared category as a string' do
      parent_class.feature_category :team_planning

      expect(parent_class.feature_category).to eq('team_planning')
    end

    it 'inherits the category from a superclass' do
      parent_class.feature_category :team_planning

      expect(child_class.feature_category).to eq('team_planning')
    end

    it 'prefers the category declared on a subclass' do
      parent_class.feature_category :team_planning
      child_class.feature_category :source_code_management

      expect(child_class.feature_category).to eq('source_code_management')
      expect(parent_class.feature_category).to eq('team_planning')
    end

    context 'when extended onto a module' do
      let(:interface) { Module.new { extend Gitlab::Graphql::FeatureCategory } }

      it 'returns nil when no category is declared' do
        expect(interface.feature_category).to be_nil
      end

      it 'returns the declared category' do
        interface.feature_category :team_planning

        expect(interface.feature_category).to eq('team_planning')
      end
    end
  end
end
