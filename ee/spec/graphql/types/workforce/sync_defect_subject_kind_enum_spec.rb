# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['WorkforceSyncDefectSubjectKind'], feature_category: :value_stream_management do
  it 'exposes every subject kind of the model' do
    expect(described_class.values.transform_values(&:value)).to eq(
      'PERSON' => 'person', 'WORKFORCE_UNIT' => 'workforce_unit', 'MEMBERSHIP' => 'membership'
    )
  end
end
