# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['MergeRequestRiskAssessmentStatus'], feature_category: :dap_code_review do
  it 'exposes every assessment status' do
    expect(described_class.values.keys).to match_array(%w[RUNNING COMPLETED FAILED])
  end
end
