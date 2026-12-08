# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['PackageMetadataAdvisorySyncStatus'], feature_category: :software_composition_analysis do
  it { expect(described_class.graphql_name).to eq('PackageMetadataAdvisorySyncStatus') }

  it 'has the expected fields' do
    expect(described_class).to have_graphql_fields(:synced_recently, :purl_types)
  end

  it 'filters purlTypes by up to one of each sync state' do
    expect(described_class.fields['purlTypes'].arguments.keys).to contain_exactly('status')
    expect(described_class::MAX_STATUS_FILTERS).to eq(Types::PackageMetadata::AdvisorySyncStateEnum.values.size)
  end

  it 'accepts ai_workflows tokens on every field' do
    described_class.fields.each_value do |field|
      expect(field.instance_variable_get(:@scopes)).to include(:ai_workflows)
    end
  end
end
