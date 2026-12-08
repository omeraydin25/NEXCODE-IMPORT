# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Types::PermissionTypes::Requirement, feature_category: :requirements_management do
  include GraphqlHelpers

  it 'exposes the requirement permission fields' do
    expected_permissions = [
      :read_requirement, :update_requirement, :destroy_requirement, :admin_requirement, :create_requirement
    ]

    expect(described_class).to have_graphql_fields(expected_permissions).only
  end

  describe 'destroyRequirement' do
    let_it_be(:project) { create(:project) }
    let_it_be(:requirement) { create(:work_item, :requirement, project: project).requirement }
    let_it_be(:owner) { create(:user, owner_of: project) }
    let_it_be(:maintainer) { create(:user, maintainer_of: project) }

    before do
      stub_licensed_features(requirements: true)
    end

    it 'resolves from delete_requirement' do
      expect(resolve_field(:destroy_requirement, requirement, current_user: owner)).to be(true)
    end

    it 'is false for a user without delete_requirement' do
      expect(resolve_field(:destroy_requirement, requirement, current_user: maintainer)).to be(false)
    end
  end
end
