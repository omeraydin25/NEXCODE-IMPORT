# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['GitlabSubscriptionUsageBlockedCapType'],
  feature_category: :consumables_cost_management do
  it 'maps each cap type to the string CustomersDot returns from blockedStatuses' do
    expect(described_class.values.transform_values(&:value)).to eq(
      'FLAT_USER_CAP' => 'FLAT_USER_CAP',
      'USER_OVERRIDE_CAP' => 'USER_OVERRIDE_CAP',
      'DAILY_FLAT_USER_CAP' => 'DAILY_FLAT_USER_CAP',
      'DAILY_USER_OVERRIDE_CAP' => 'DAILY_USER_OVERRIDE_CAP',
      'SPEND_PROFILE_SHARED_CAP' => 'SPEND_PROFILE_SHARED_CAP'
    )
  end
end
