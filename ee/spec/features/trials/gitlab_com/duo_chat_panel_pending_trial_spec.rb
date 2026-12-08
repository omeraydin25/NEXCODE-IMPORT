# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Duo Chat panel on the new project page after trial signup',
  :saas_gitlab_com_subscriptions, :saas_subscriptions_trials, :js, :use_clean_rails_memory_store_caching,
  feature_category: :acquisition do
  let_it_be(:user) { create(:user, :with_namespace) }
  let_it_be(:group) { create(:group, owners: user) }

  before do
    sign_in(user)
  end

  context 'when the trial is still being applied' do
    before do
      GitlabSubscriptions::Trials::PendingTrialMarker.set(group.id)
    end

    it 'shows the trial pending state instead of the start trial CTA' do
      open_duo_panel

      within_testid('trial-pending-empty-state') do
        expect(page).to have_text('Your trial is being set up')
        expect(page).to have_button('Refresh page')
      end

      expect(page).to have_no_testid('start-trial-link')
    end
  end

  context 'when no trial is pending' do
    it 'shows the start trial CTA' do
      open_duo_panel

      expect(page).to have_testid('start-trial-link')
      expect(page).to have_no_testid('trial-pending-empty-state')
    end
  end

  def open_duo_panel
    visit new_project_path(namespace_id: group.id)

    find_by_testid('duo-disabled-toggle').click
  end
end
