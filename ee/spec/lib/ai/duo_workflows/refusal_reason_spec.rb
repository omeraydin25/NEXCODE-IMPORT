# frozen_string_literal: true

require 'fast_spec_helper'

RSpec.describe Ai::DuoWorkflows::RefusalReason, feature_category: :duo_agent_platform do
  describe '.ip_restricted?' do
    it 'is true when the header names the IP restriction' do
      expect(described_class.ip_restricted?(described_class::HEADER => 'ip_restricted')).to be(true)
    end

    it 'is false for another reason' do
      expect(described_class.ip_restricted?(described_class::HEADER => 'something_else')).to be(false)
    end

    it 'is false without the header' do
      expect(described_class.ip_restricted?({})).to be(false)
    end
  end
end
