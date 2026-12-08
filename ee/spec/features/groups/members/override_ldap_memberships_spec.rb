# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Groups > Members > Maintainer/Owner can override LDAP access levels', feature_category: :system_access do
  include ListboxHelpers
  include WaitForRequests
  include Features::MembersHelpers

  let(:johndoe)  { create(:user, name: 'John Doe') }
  let(:maryjane) { create(:user, name: 'Mary Jane') }
  let(:owner)    { create(:user) }
  let(:group)    { create(:group_with_ldap_group_link, :public) }
  let(:subgroup) { create(:group, :public, parent: group) }
  let(:project) { create(:project, namespace: group) }

  let!(:owner_member)   { create(:group_member, :owner, group: group, user: owner) }
  let!(:ldap_member)    { create(:group_member, :guest, group: group, user: johndoe, ldap: true) }
  let!(:regular_member) { create(:group_member, :guest, group: group, user: maryjane, ldap: false) }

  let(:ldap_sync_role) { 'Use LDAP sync role' }

  before do
    # We need to actually activate the LDAP config otherwise `Group#ldap_synced?` will always be false!
    allow(Gitlab.config.ldap).to receive_messages(enabled: true)

    sign_in(owner)
  end

  it 'does not allow override on project members page', :js do
    visit namespace_project_project_members_path(group, project)

    expect_read_only_role_in_drawer(find_member_row(johndoe), 'Guest')
  end

  it 'does not allow override of inherited group members', :js do
    visit group_group_members_path(subgroup)

    expect_read_only_role_in_drawer(find_member_row(johndoe), 'Guest')
  end

  it 'owner cannot override LDAP access level', :js do
    stub_application_setting(allow_group_owners_to_manage_ldap: false)

    visit group_group_members_path(group)

    within first_row do
      expect(page).not_to have_content 'LDAP'
    end

    expect_read_only_role_in_drawer(first_row, 'Guest')
  end

  it 'owner can override LDAP access level', :js do
    ldap_override_message = 'This member is an LDAP user. Changing their role will override the settings from the LDAP group sync.'

    visit group_group_members_path(group)

    within first_row do
      expect(page).to have_content 'LDAP'
      expect(page).not_to have_selector user_action_dropdown
    end

    open_role_details_drawer(first_row, 'Guest')

    page.within(role_details_drawer) do
      select_from_listbox('Reporter', from: ldap_sync_role)

      expect(page).to have_content ldap_override_message

      click_button 'Update role'

      expect(page).to have_content 'Role was successfully updated.'
    end

    expect(ldap_member.reload).to have_attributes(override: true, access_level: Gitlab::Access::REPORTER)

    refresh # the override should still be there after a refresh

    within first_row do
      expect(page).to have_content 'Overridden'
    end

    open_role_details_drawer(first_row, 'Reporter')

    page.within(role_details_drawer) do
      select_from_listbox(ldap_sync_role, from: 'Reporter')
      click_button 'Update role'

      expect(page).to have_content 'Reverted to LDAP group sync settings.'
    end

    expect(ldap_member.reload.override).to be(false)

    refresh

    within second_row do
      expect(page).not_to have_content 'LDAP'
      expect(page).not_to have_selector user_action_dropdown
    end

    open_role_details_drawer(second_row, 'Guest')

    page.within(role_details_drawer) do
      toggle_listbox('Guest')

      expect_no_listbox_item(ldap_sync_role)
    end
  end
end
