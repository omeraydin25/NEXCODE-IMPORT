# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Merge Trains Skip Train Setting', :js, feature_category: :merge_trains do
  let_it_be_with_reload(:project) { create(:project) }
  let_it_be(:user) { create(:user, maintainer_of: project) }

  before do
    stub_licensed_features(merge_pipelines: true, merge_trains: true)
    sign_in(user)
  end

  context 'when visiting the project settings page' do
    before do
      visit project_settings_merge_requests_path(project)
    end

    it 'is unchecked by default' do
      expect(find('#project_merge_trains_skip_train_allowed')).not_to be_checked
    end

    it 'can be enabled' do
      page.within('#project-merge-options') do
        check _('Merge immediately without restarting the merge train')
        expect(find('#project_merge_trains_skip_train_allowed')).to be_checked
      end

      page.within('#js-merge-request-settings') do
        click_button('Save changes')
      end

      expect(page).to have_text(
        format(_("Project '%{project_name}' was successfully updated."), project_name: project.name)
      )

      expect(project.ci_cd_settings.reload.merge_trains_skip_train_allowed).to be(true)
    end
  end

  context 'when the feature flag is disabled' do
    before do
      stub_feature_flags(merge_trains_skip_train: false)
      visit project_settings_merge_requests_path(project)
    end

    it 'does not show the checkbox', :aggregate_failures do
      expect(page).to have_text(s_('ProjectSettings|Enable merge trains'))
      expect(page).to have_no_field('project_merge_trains_skip_train_allowed')
    end
  end
end
