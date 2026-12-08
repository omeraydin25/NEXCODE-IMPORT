# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Utils::DelegatorOverride::Error do
  let(:error) { described_class.new('foo', 'Target', '/path/to/target', 'Delegator', '/path/to/delegator') }

  describe '#to_s' do
    subject { error.to_s }

    it 'returns the formatted error message' do
      expected = "Delegator#foo is overriding Target#foo. " \
        "delegator_location: /path/to/delegator target_location: /path/to/target"
      expect(subject).to eq(expected)
    end
  end
end
