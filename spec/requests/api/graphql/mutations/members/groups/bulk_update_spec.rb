# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'GroupMemberBulkUpdate', feature_category: :groups_and_projects do
  include GraphqlHelpers

  let_it_be(:parent_group) { create(:group) }
  let_it_be(:parent_group_member) { create(:group_member, group: parent_group) }
  let_it_be(:group) { create(:group, parent: parent_group) }
  let_it_be(:source) { group }
  let_it_be(:member_type) { :group_member }
  let_it_be(:mutation_name) { :group_member_bulk_update }
  let_it_be(:source_id_key) { 'group_id' }
  let_it_be(:response_member_field) { 'groupMembers' }

  it_behaves_like 'members bulk update mutation'

  context 'when the user cannot update group members' do
    let_it_be(:current_user) { create(:user) }
    let_it_be(:member) { create(:group_member, group: group) }

    let(:mutation) do
      graphql_mutation(mutation_name, {
        source_id_key => group.to_global_id.to_s,
        'user_ids' => [member.user.to_global_id.to_s],
        'access_level' => 'GUEST'
      })
    end

    before_all do
      group.add_owner(current_user)
    end

    before do
      stub_ability(current_user, group, update_group_member: false)
    end

    it_behaves_like 'a mutation that returns a top-level access error'
  end
end
