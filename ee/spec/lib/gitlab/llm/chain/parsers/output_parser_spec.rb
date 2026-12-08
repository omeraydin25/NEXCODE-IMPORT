# frozen_string_literal: true

require 'fast_spec_helper'

RSpec.describe Gitlab::Llm::Chain::Parsers::OutputParser, feature_category: :chat_engine do
  subject(:parser) { described_class.new(output: nil) }

  describe '#parse' do
    it 'raises' do
      expect { parser.parse }.to raise_error(NotImplementedError)
    end
  end
end
