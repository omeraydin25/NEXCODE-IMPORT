# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Types::PermissionTypes::Environment, feature_category: :continuous_delivery do
  it 'exposes the update, destroy, and stop environment permissions' do
    expected_permissions = [
      :update_environment, :destroy_environment, :stop_environment
    ]

    expected_permissions.each do |permission|
      expect(described_class).to have_graphql_field(permission)
    end
  end

  describe 'destroyEnvironment' do
    include GraphqlHelpers

    let_it_be(:project) { create(:project) }
    let_it_be(:environment) { create(:environment, project: project, state: :stopped) }
    let_it_be(:user) { create(:user, developer_of: project) }

    it 'resolves from delete_environment' do
      expect(resolve_field(:destroy_environment, environment, current_user: user)).to be(true)
    end
  end
end
