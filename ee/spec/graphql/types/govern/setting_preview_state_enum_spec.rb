# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['GovernSettingPreviewState'], feature_category: :security_policy_management do
  it 'covers every state the preview service ranks' do
    expect(described_class.values.transform_values(&:value))
      .to eq(::Govern::PolicyEngine::PreviewService::STATE_RANK.index_by { |state| state.to_s.upcase })
  end
end
