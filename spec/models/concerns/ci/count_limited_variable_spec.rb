# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ci::CountLimitedVariable, feature_category: :continuous_integration do
  let(:includer) do
    Class.new do
      include ActiveModel::Model
      include Ci::CountLimitedVariable

      def self.name
        'DummyCountLimitedVariable'
      end
    end
  end

  describe 'the contract an includer has to satisfy' do
    it 'requires a docs link, so no includer inherits another type the error points at' do
      expect { includer.limits_doc_link }
        .to raise_error(Gitlab::AbstractMethodError, /must define \.limits_doc_link/)
    end

    it 'requires the feature flag check that gates the limit' do
      expect { includer.new.send(:count_limit_enforced?) }
        .to raise_error(Gitlab::AbstractMethodError, /must define #count_limit_enforced\?/)
    end

    it 'requires the record holding the plan limits' do
      expect { includer.new.send(:count_limit_owner) }
        .to raise_error(Gitlab::AbstractMethodError, /must define #count_limit_owner/)
    end
  end
end
