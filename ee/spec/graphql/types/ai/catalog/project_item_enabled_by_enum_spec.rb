# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['AiCatalogProjectItemEnabledBy'], feature_category: :ai_catalog_curation do
  it 'exposes the ways an item can be enabled in a project' do
    expect(described_class.values.keys).to match_array(%w[DIRECT GROUP_INHERITANCE NONE])
  end
end
