# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Instance-level Member Roles', feature_category: :permissions do
  include ListboxHelpers

  let_it_be(:admin) { create(:admin) }
  let_it_be(:custom_role) { create(:member_role, :instance) }

  let(:name) { 'My custom role' }
  let(:description) { 'My role description' }
  let(:access_level) { 'Developer' }

  before do
    stub_licensed_features(custom_roles: true)
  end

  def create_role(access_level, name, description)
    click_button s_('MemberRole|New role')
    click_link s_('MemberRole|Member role')
    wait_for_requests

    fill_in 'Name', with: name
    fill_in 'Description', with: description
    select_from_listbox access_level, from: 'Select a role'

    page.find('label', text: 'Manage vulnerabilities').click

    click_button s_('MemberRole|Create role')
    expect(page).to have_text(name)
  end

  shared_examples 'creates a new custom role' do
    it 'and displays it' do
      create_role(access_level, name, description)

      created_member_role = MemberRole.find_by(name: name)

      expect(created_member_role).not_to be_nil

      expect(page).to have_text("#{created_member_role.name} Custom member role #{created_member_role.description}")
    end
  end

  shared_examples 'deletes a custom role' do
    context 'when no user is assigned to the role' do
      it 'deletes the custom role' do
        page.all('td .gl-disclosure-dropdown').last.click
        click_button s_('MemberRole|Delete role')

        wait_for_requests

        click_button s_('MemberRole|Delete role')

        wait_for_requests

        expect(page).to have_text(s_('MemberRole|Role successfully deleted.'))
      end
    end

    context 'when a user is assigned to the role' do
      before do
        create(:group_member, :developer, member_role: custom_role)

        page.refresh
      end

      it 'disables the delete role button' do
        page.all('td .gl-disclosure-dropdown').last.click
        expect(page).to have_button s_('MemberRole|Delete role'), disabled: true
      end
    end
  end

  describe 'when in admin mode', :enable_admin_mode do
    before do
      sign_in(admin)
    end

    context 'when on self-managed', :js do
      before do
        stub_saas_features(gitlab_com_subscriptions: false)

        visit admin_application_settings_roles_and_permissions_path
      end

      it_behaves_like 'creates a new custom role'

      context 'with quarantine',
        quarantine: 'https://gitlab.com/gitlab-org/quality/test-failure-issues/-/issues/3423' do
        it_behaves_like 'deletes a custom role'
      end
    end

    context 'when on SaaS', :saas_gitlab_com_subscriptions do
      it 'renders the page' do
        visit admin_application_settings_roles_and_permissions_path

        expect(page).to have_gitlab_http_status(:ok)
      end
    end
  end
end
