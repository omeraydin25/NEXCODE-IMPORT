# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['PackageStatus'], feature_category: :package_registry do
  it 'exposes all package statuses' do
    expect(described_class.values.keys).to match_array(
      %w[DEFAULT DEPRECATED HIDDEN PROCESSING ERROR PENDING_DESTRUCTION]
    )
  end
end
