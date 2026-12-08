# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Mcp::Tools::Concerns::Constants, feature_category: :mcp_server do
  let(:test_class) do
    Class.new do
      include Mcp::Tools::Concerns::Constants
    end
  end

  describe 'VERSIONS' do
    it 'is a deprecated alias of Versionable::VERSIONS' do
      expect(test_class::VERSIONS).to be(Mcp::Tools::Concerns::Versionable::VERSIONS)
    end
  end

  describe 'MARKDOWN_TEXT_MAX_LENGTH' do
    it 'caps long-form markdown fields at 1,048,576 characters' do
      expect(test_class::MARKDOWN_TEXT_MAX_LENGTH).to eq(1_048_576)
    end
  end
end
