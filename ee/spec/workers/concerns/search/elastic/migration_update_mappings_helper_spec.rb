# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Search::Elastic::MigrationUpdateMappingsHelper, feature_category: :global_search do
  let(:helper) { instance_double(Search::Elastic::Helper, refresh_index: nil, get_mapping: live_mapping) }
  let(:migration_class) do
    Class.new do
      include Search::Elastic::MigrationUpdateMappingsHelper

      attr_reader :helper

      def initialize(helper)
        @helper = helper
      end

      def index_name
        'test-index'
      end

      private

      def new_mappings
        { context: { type: 'object', properties: { first: { type: 'keyword' }, second: { type: 'keyword' } } } }
      end
    end
  end

  subject(:migration) { migration_class.new(helper) }

  describe '#completed?' do
    context 'when the field is not mapped' do
      let(:live_mapping) { { 'other' => { 'type' => 'keyword' } } }

      it { is_expected.not_to be_completed }
    end

    context 'when the object is mapped without some of its properties' do
      let(:live_mapping) { { 'context' => { 'properties' => { 'first' => { 'type' => 'keyword' } } } } }

      it { is_expected.not_to be_completed }
    end

    context 'when the object is mapped without any properties' do
      let(:live_mapping) { { 'context' => { 'type' => 'object' } } }

      it { is_expected.not_to be_completed }
    end

    context 'when the object is mapped with all of its properties' do
      let(:live_mapping) do
        { 'context' => { 'properties' => { 'first' => { 'type' => 'keyword' }, 'second' => { 'type' => 'keyword' } } } }
      end

      it { is_expected.to be_completed }
    end
  end
end
