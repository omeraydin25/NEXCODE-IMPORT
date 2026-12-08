# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Geo::Tools::Resolutions::MissingFileRules::Default, feature_category: :geo_replication do
  describe '.type_name' do
    it 'is not implemented by default' do
      expect { described_class.type_name }.to raise_error(Gitlab::AbstractMethodError)
    end
  end

  describe '.model' do
    it 'is not implemented by default' do
      expect { described_class.model }.to raise_error(Gitlab::AbstractMethodError)
    end
  end

  describe '#dump_extras' do
    it 'adds nothing to the dump line by default' do
      expect(described_class.new.dump_extras(build_stubbed(:upload))).to eq({})
    end
  end
end
