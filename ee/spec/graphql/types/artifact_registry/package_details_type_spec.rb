# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Types::ArtifactRegistry::PackageDetailsType, feature_category: :artifact_registry do
  using RSpec::Parameterized::TableSyntax

  specify { expect(described_class.graphql_name).to eq('ArtifactRegistryPackageDetails') }

  it 'unions the package detail formats' do
    expect(described_class.possible_types).to contain_exactly(
      ::Types::ArtifactRegistry::MavenPackageDetailsType,
      ::Types::ArtifactRegistry::NpmPackageDetailsType,
      ::Types::ArtifactRegistry::GoPackageDetailsType,
      ::Types::ArtifactRegistry::RpmPackageDetailsType,
      ::Types::ArtifactRegistry::DebianPackageDetailsType
    )
  end

  describe '.resolve_type' do
    let(:organization) { build_stubbed(:organization) }
    let(:repository) do
      ::ArtifactRegistry::RepositoryPresenter.new(
        ::ArtifactRegistry::Repository.new('name' => 'maven-releases', 'format' => 'maven'),
        organization: organization
      )
    end

    def wrapped(value_object)
      ::ArtifactRegistry::ArtifactPresenter.new(value_object, repository: repository)
    end

    where(:value_class, :expected_type) do
      ::ArtifactRegistry::MavenPackage  | ::Types::ArtifactRegistry::MavenPackageDetailsType
      ::ArtifactRegistry::NpmPackage    | ::Types::ArtifactRegistry::NpmPackageDetailsType
      ::ArtifactRegistry::GoPackage     | ::Types::ArtifactRegistry::GoPackageDetailsType
      ::ArtifactRegistry::RpmPackage    | ::Types::ArtifactRegistry::RpmPackageDetailsType
      ::ArtifactRegistry::DebianPackage | ::Types::ArtifactRegistry::DebianPackageDetailsType
    end

    with_them do
      let(:package) { value_class.new('id' => 'a1b2c3d4-0000-0000-0000-000000000000') }

      it 'resolves the package to its format detail type' do
        expect(described_class.resolve_type(package, {})).to be(expected_type)
      end

      it 'unwraps a presenter and resolves the wrapped package to its format detail type' do
        expect(described_class.resolve_type(wrapped(package), {})).to be(expected_type)
      end
    end

    it 'unwraps a Simple presenter too, not only the Delegated one' do
      package = ::ArtifactRegistry::MavenPackage.new('id' => 'a1b2c3d4-0000-0000-0000-000000000000')

      expect(described_class.resolve_type(::Gitlab::View::Presenter::Simple.new(package), {}))
        .to be(::Types::ArtifactRegistry::MavenPackageDetailsType)
    end

    it 'rejects a value object no member type covers' do
      expect { described_class.resolve_type(::ArtifactRegistry::Image.new, {}) }
        .to raise_error(described_class::TypeNotSupportedError)
    end
  end
end
