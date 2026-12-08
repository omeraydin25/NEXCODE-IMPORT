# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::RiskAssessment::CalculateScoreWorker, feature_category: :dap_code_review do
  it 'does nothing' do
    expect(described_class.new.perform(1, 'sha', { 'claims' => {} }, 1)).to be_nil
  end
end
