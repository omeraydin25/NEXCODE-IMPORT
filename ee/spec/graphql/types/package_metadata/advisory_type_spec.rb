# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Types::PackageMetadata::AdvisoryType, feature_category: :software_composition_analysis do
  include GraphqlHelpers

  specify { expect(described_class.graphql_name).to eq('PackageMetadataAdvisory') }

  it 'has the expected fields' do
    expected_fields = %w[
      advisory_xid
      affected_packages
      created_at
      cve
      cvss_v2
      cvss_v3
      description
      id
      identifiers
      published_date
      source_xid
      title
      updated_at
      urls
    ]

    expect(described_class).to have_graphql_fields(*expected_fields)
  end

  describe 'source_xid field' do
    it 'returns the correct enum type' do
      expect(described_class.fields['sourceXid'])
        .to have_non_null_graphql_type(Types::PackageMetadata::AdvisorySourceEnum)
    end
  end

  it 'requires read_metadata on the instance from a granular token', :aggregate_failures do
    directive = described_class.directives.find { |d| d.is_a?(::Directives::Authz::GranularScope) }

    expect(directive.arguments[:permissions]).to eq(%w[read_metadata])
    expect(directive.arguments[:boundary_type]).to eq('instance')
  end

  describe '.authorization_scopes' do
    it 'allows ai_workflows scope token' do
      expect(described_class.authorization_scopes).to include(:ai_workflows)
    end
  end

  describe 'fields with :ai_workflows scope' do
    described_class.fields.each_key do |field_name|
      it "includes :ai_workflows scope for the #{field_name} field" do
        expect(described_class.fields[field_name]).to include_graphql_scopes(:ai_workflows)
      end
    end
  end
end
