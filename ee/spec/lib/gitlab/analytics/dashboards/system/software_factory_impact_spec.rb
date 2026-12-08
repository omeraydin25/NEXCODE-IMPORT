# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Software Factory Impact system dashboard', feature_category: :value_stream_management do
  let(:dashboard) { Analytics::CustomDashboards::SystemDashboardsLoader.find_by_slug('software_factory_impact') }

  it 'passes schema validation' do
    expect(dashboard.errors).to be_empty
  end

  it 'is gated by the sf_impact_m1 feature flag' do
    expect(dashboard.config.dig('constraints', 'feature_flag')).to eq('sf_impact_m1')
  end
end
