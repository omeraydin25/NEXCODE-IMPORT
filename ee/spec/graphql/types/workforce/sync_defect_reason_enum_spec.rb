# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['WorkforceSyncDefectReason'], feature_category: :value_stream_management do
  it 'exposes every reason of the model' do
    expect(described_class.values.keys).to match_array(Workforce::SyncDefect.reasons.keys.map(&:upcase))
  end
end
