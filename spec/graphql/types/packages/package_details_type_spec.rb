# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['PackageDetailsType'], feature_category: :package_registry do
  include GraphqlHelpers

  specify { expect(described_class.description).to eq('Represents a package details in the Package Registry') }
  specify { expect(described_class).to require_graphql_authorizations(:read_package) }
  specify { expect(described_class).to expose_permissions_using(Types::PermissionTypes::Package) }

  it 'includes all the package fields' do
    expected_fields = %w[
      id name version created_at updated_at package_type tags project
      pipelines versions package_files dependency_links public_package
      npm_url maven_url conan_url nuget_url pypi_url pypi_setup_url
      composer_url composer_config_repository_url user_permissions
    ]

    expect(described_class).to include_graphql_fields(*expected_fields)
  end

  describe 'dependency_links' do
    let_it_be(:dependency_link) { create(:packages_dependency_link, :rubygems) }
    let_it_be(:user) { create(:user, developer_of: dependency_link.package.project) }

    subject(:links) { resolve_field(:dependency_links, dependency_link.package, current_user: user).items }

    it 'returns the dependency links for a RubyGems package' do
      expect(links).to contain_exactly(dependency_link)
    end
  end
end
