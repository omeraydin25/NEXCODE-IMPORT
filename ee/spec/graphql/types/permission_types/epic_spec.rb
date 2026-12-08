# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Types::PermissionTypes::Epic, feature_category: :portfolio_management do
  specify do
    expected_permissions = [:read_epic, :read_epic_iid, :update_epic, :destroy_epic,
      :admin_epic, :create_epic, :create_note, :award_emoji, :admin_epic_relation]

    expected_permissions.each do |permission|
      expect(described_class).to have_graphql_field(permission)
    end
  end

  describe 'destroyEpic' do
    include GraphqlHelpers

    let_it_be(:group) { create(:group) }
    let_it_be(:epic) { create(:epic, group: group) }
    let_it_be(:user) { create(:user, owner_of: group) }

    before do
      stub_licensed_features(epics: true)
    end

    it 'resolves from delete_epic' do
      expect(resolve_field(:destroy_epic, epic, current_user: user)).to be(true)
    end

    it 'is false when delete_epic is denied' do
      stub_ability(user, epic, delete_epic: false)

      expect(resolve_field(:destroy_epic, epic, current_user: user)).to be(false)
    end
  end
end
