# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Types::PackageMetadata::AffectedPackageType, feature_category: :software_composition_analysis do
  include GraphqlHelpers

  specify { expect(described_class.graphql_name).to eq('PackageMetadataAffectedPackage') }

  it 'has the expected fields' do
    expected_fields = %w[
      affected_range
      distro_version
      fixed_versions
      package_name
      purl_type
      solution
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

  describe 'field values' do
    let(:user) { build_stubbed(:user) }

    it 'returns the solution text when the solution is empty' do
      affected_package = build_stubbed(:pm_affected_package, advisory: nil, solution: nil, fixed_versions: %w[1.2.3])

      expect(resolve_field(:solution, affected_package, current_user: user)).to eq('Upgrade to version 1.2.3 or above')
    end

    it 'returns null for an empty distro version' do
      affected_package = build_stubbed(:pm_affected_package, advisory: nil, distro_version: '')

      expect(resolve_field(:distro_version, affected_package, current_user: user)).to be_nil
    end

    it 'returns the distro version of an operating system package' do
      affected_package = build_stubbed(:pm_affected_package,
        advisory: nil, purl_type: :deb, distro_version: 'debian 12')

      expect(resolve_field(:distro_version, affected_package, current_user: user)).to eq('debian 12')
    end
  end
end
