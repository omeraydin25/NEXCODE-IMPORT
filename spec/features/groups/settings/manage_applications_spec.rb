# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'User manages applications', feature_category: :groups_and_projects do
  let_it_be(:group) { create(:group) }
  let_it_be(:user) { create(:user) }
  let_it_be(:new_application_path) { group_settings_applications_path(group) }
  let_it_be(:index_path) { group_settings_applications_path(group) }

  before do
    group.add_owner(user)
    sign_in(user)
  end

  include_examples 'manage applications'

  describe 'fine-grained permissions', :js do
    include ListboxHelpers

    let_it_be(:subgroup) { create(:group, parent: group, name: 'Widgets') }

    let(:granular_oauth_tokens_enabled) { true }

    before do
      stub_feature_flags(granular_oauth_tokens: granular_oauth_tokens_enabled)
      visit group_settings_applications_path(group)
      click_button 'Add new application'

      fill_in :authn_oauth_application_name, with: 'MCP application'
      fill_in :authn_oauth_application_redirect_uri, with: 'https://foo.bar/callback'
      check :authn_oauth_application_scopes_mcp
    end

    it 'creates an application with permissions on the user and on a subgroup', :aggregate_failures do
      click_button 'Add group or project'
      select_listbox_item subgroup.full_path, exact_text: true

      select_permission(category: 'Groups', resource: 'Avatar', action: 'Read')

      within_testid('access-selector') do
        click_button 'User'
      end

      select_permission(category: 'Duo', resource: 'MCP tool', action: 'Execute')

      click_on 'Save application'

      expect(page).to have_text 'Application ID'
      within_testid('granular-scopes') do
        expect(page).to have_text('MCP tool: Execute')
        expect(page).to have_text("#{subgroup.full_path} Group")
        expect(page).to have_text('Avatar: Read')
      end
    end

    it 'requires at least one group or project for group and project permissions', :aggregate_failures do
      select_permission(category: 'Groups', resource: 'Avatar', action: 'Read')

      click_on 'Save application'

      expect(page).to have_text('At least one group or project is required.')
      expect(page).to have_no_text 'Application ID'

      click_button 'Add group or project'
      select_listbox_item subgroup.full_path, exact_text: true
      click_on 'Save application'

      expect(page).to have_text 'Application ID'
    end

    it 'creates a legacy application when nothing is selected' do
      click_on 'Save application'

      expect(page).to have_text 'Application ID'
      expect(page).to have_no_text 'Fine-grained permissions'
    end

    context 'when the feature flag is disabled' do
      let(:granular_oauth_tokens_enabled) { false }

      it 'does not offer fine-grained permissions' do
        expect(page).to have_no_text 'Fine-grained permissions'
      end
    end

    def select_permission(category:, resource:, action:)
      within_testid('resource-tree') do
        click_button "Toggle #{category} category"
        check resource
      end

      within(find_by_testid('selected-resource', text: resource)) do
        click_button 'Select permissions'
        select_listbox_item action
      end
    end
  end
end
