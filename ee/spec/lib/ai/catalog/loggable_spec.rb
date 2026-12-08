# frozen_string_literal: true

require 'fast_spec_helper'
require 'labkit/fields'
require 'gitlab/safe_request_store'

RSpec.describe Ai::Catalog::Loggable, feature_category: :ai_catalog_curation do
  let(:test_class) do
    Class.new do
      include Ai::Catalog::Loggable

      def self.name
        'Ai::Catalog::TestClass'
      end
    end
  end

  let(:instance) { test_class.new }

  describe '#ai_catalog_logger' do
    it 'builds a Ai::Catalog::Logger with default_attributes containing the class name' do
      logger = instance.ai_catalog_logger

      expect(logger.default_attributes).to match(hash_including('class_name' => 'Ai::Catalog::TestClass'))
      expect(logger).to be_a(Ai::Catalog::Logger)
    end

    it 'keeps a separate context for each object in the same request', :aggregate_failures do
      other_class = Class.new do
        include Ai::Catalog::Loggable

        def self.name
          'Ai::Catalog::OtherTestClass'
        end
      end

      Gitlab::SafeRequestStore.ensure_request_store do
        logger = instance.ai_catalog_logger
        other_logger = other_class.new.ai_catalog_logger

        expect(logger).not_to be(other_logger)
        expect(logger.default_attributes).to include('class_name' => 'Ai::Catalog::TestClass')
        expect(other_logger.default_attributes).to include('class_name' => 'Ai::Catalog::OtherTestClass')
      end
    end
  end
end
