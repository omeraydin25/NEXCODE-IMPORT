# frozen_string_literal: true

require 'fast_spec_helper'

RSpec.describe AntiAbuse::IdentityVerification::ArkoseFallbackResponse, feature_category: :instance_resiliency do
  subject(:response) { described_class.new('Arkose is down') }

  it { is_expected.to be_fallback }
  it { is_expected.to have_attributes(reason: 'Arkose is down') }
end
