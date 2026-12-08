# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['PackageMetadataAdvisorySync'], feature_category: :software_composition_analysis do
  it { expect(described_class.graphql_name).to eq('PackageMetadataAdvisorySync') }

  it 'has the expected fields' do
    expect(described_class).to have_graphql_fields(:purl_type, :status, :last_synced_at)
  end

  it 'accepts ai_workflows tokens on every field' do
    described_class.fields.each_value do |field|
      expect(field.instance_variable_get(:@scopes)).to include(:ai_workflows)
    end
  end
end
