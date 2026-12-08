# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Group > Settings > GitLab Duo > Code Suggestions setting', :js, :saas,
  feature_category: :code_suggestions do
  let_it_be(:user) { create(:user) }
  let_it_be_with_reload(:group) { create(:group, owners: user) }

  before_all do
    create(:gitlab_subscription, :ultimate, namespace: group)
    create(:gitlab_subscription_add_on_purchase, :duo_enterprise, namespace: group)
  end

  before do
    stub_licensed_features(code_suggestions: true, ai_features: true)
    stub_saas_features(gitlab_com_subscriptions: true)
    stub_request(:get, "https://cloud.gitlab.com/ai/v1/models%2Fdefinitions")
      .to_return(status: 200, body: { 'models' => [], 'unit_primitives' => [] }.to_json,
        headers: { 'Content-Type' => 'application/json' })
    sign_in(user)
  end

  it 'turns Code Suggestions off for the group and locks it', :aggregate_failures do
    visit group_settings_gitlab_duo_configuration_index_path(group)

    within_testid('duo-code-suggestions-settings') do
      find('[data-testid="duo-code-suggestions-toggle"] button').click
    end

    click_button 'Save changes'

    expect(page).to have_text('Group was successfully updated')

    settings = group.reload.namespace_settings
    expect(settings.duo_code_suggestions_enabled).to be(false)
    expect(settings.lock_duo_code_suggestions_enabled).to be(true)
  end

  context 'when the feature flag for the redesigned page is off' do
    before do
      stub_feature_flags(duo_group_agent_readiness_settings: false)
    end

    it 'turns Code Suggestions off from the classic page', :aggregate_failures do
      visit group_settings_gitlab_duo_configuration_index_path(group)

      within_testid('duo-code-suggestions-settings') do
        uncheck 'Allow Code Suggestions'
      end

      click_button 'Save changes'

      expect(page).to have_text('Group was successfully updated')
      expect(group.reload.namespace_settings.duo_code_suggestions_enabled).to be(false)
    end
  end
end
