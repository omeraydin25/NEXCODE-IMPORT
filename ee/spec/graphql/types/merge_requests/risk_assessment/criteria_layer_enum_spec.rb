# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['MergeRequestRiskCriteriaLayer'], feature_category: :dap_code_review do
  it 'maps every criteria layer to its stored value' do
    expect(described_class.values.transform_values(&:value)).to eq(
      'INSTANCE' => 'instance', 'GROUP' => 'group', 'PROJECT' => 'project'
    )
  end
end
