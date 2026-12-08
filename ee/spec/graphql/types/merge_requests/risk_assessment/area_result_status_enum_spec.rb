# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['MergeRequestRiskAreaResultStatus'], feature_category: :dap_code_review do
  it 'maps every area result status to its stored value' do
    expect(described_class.values.transform_values(&:value)).to eq('ASSESSED' => 'assessed', 'SKIPPED' => 'skipped')
  end
end
