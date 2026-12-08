# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['PackagePermissions'], feature_category: :package_registry do
  include GraphqlHelpers

  it 'has the expected fields' do
    expected_permissions = [:destroy_package]

    expect(described_class).to have_graphql_fields(expected_permissions).only
  end

  describe 'destroyPackage' do
    let_it_be(:project) { create(:project) }
    let_it_be(:package) { create(:generic_package, project: project) }
    let_it_be(:maintainer) { create(:user, maintainer_of: project) }
    let_it_be(:developer) { create(:user, developer_of: project) }

    it 'resolves from delete_package' do
      expect(resolve_field(:destroy_package, package, current_user: maintainer)).to be(true)
    end

    it 'is false for a user without delete_package' do
      expect(resolve_field(:destroy_package, package, current_user: developer)).to be(false)
    end
  end
end
