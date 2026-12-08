# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['MergeRequestRiskLevel'], feature_category: :dap_code_review do
  it 'exposes every risk level' do
    expect(described_class.values.keys).to match_array(%w[LOW MEDIUM HIGH CRITICAL])
  end
end
