# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Types::PackageMetadata::AdvisoryIdentifierType, feature_category: :software_composition_analysis do
  include GraphqlHelpers

  specify { expect(described_class.graphql_name).to eq('PackageMetadataAdvisoryIdentifier') }

  it 'has the expected fields' do
    expected_fields = %w[
      type
      name
      value
      url
    ]

    expect(described_class).to have_graphql_fields(*expected_fields)
  end

  it 'skips granular token authorization because the parent authorizes' do
    directive = described_class.directives.find { |d| d.is_a?(::Directives::Authz::GranularScope) }

    expect(directive.arguments[:skip_reason]).to eq('parent_authorizes')
    expect(directive.arguments[:parent_authorizes]).to eq(%w[read_metadata])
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
