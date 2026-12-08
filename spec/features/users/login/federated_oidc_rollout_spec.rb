# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Federated OIDC rollout buttons', feature_category: :system_access do
  let(:github_button) { '[data-testid="github-login-button"]' }

  before do
    stub_feature_flags(iam_federated_login: true)
    allow(Devise).to receive(:omniauth_providers).and_return(%i[github iam_github chatgpt iam_chatgpt])

    allow_next_instance_of(ActionDispatch::Routing::RoutesProxy) do |routes|
      %w[iam_github chatgpt iam_chatgpt].each do |provider|
        allow(routes).to receive(:"user_#{provider}_omniauth_authorize_path").and_return("/users/auth/#{provider}")
      end
    end
  end

  # @note The sign-in page stores a session, so the sign-up page has a session id to roll out on.
  def visit_sign_up_page
    visit new_user_session_path
    visit new_user_registration_path
  end

  def expect_one_github_button(path)
    expect(page).to have_css("form[action^='/users/auth/']", text: 'GitHub', count: 1)
    expect(page).to have_css("form[action='#{path}']", text: 'GitHub')
  end

  context 'when the rollout flag is on for the visitor' do
    it 'shows one GitHub button that starts iam_github on the sign-in page' do
      visit new_user_session_path

      expect(page).to have_css(github_button, count: 1)
      expect(page).to have_css("form[action='/users/auth/iam_github'] #{github_button}")
    end

    it 'shows one GitHub button that starts iam_github on the sign-up page' do
      visit_sign_up_page

      expect_one_github_button('/users/auth/iam_github')
    end
  end

  context 'when the rollout flag is off' do
    before do
      stub_feature_flags(federated_oidc_rollout_github: false, federated_oidc_rollout_chatgpt: false)
    end

    context 'when the direct providers are disabled for sign-in' do
      before do
        stub_application_setting(disabled_oauth_sign_in_sources: %w[github chatgpt])
      end

      it 'shows one GitHub and one ChatGPT button that start the iam_ providers on the sign-in page' do
        visit new_user_session_path

        expect(page).to have_css(github_button, count: 1)
        expect(page).to have_css("form[action='/users/auth/iam_github'] #{github_button}")
        expect(page).to have_css("form[action^='/users/auth/']", text: 'ChatGPT', count: 1)
        expect(page).to have_css("form[action='/users/auth/iam_chatgpt']", text: 'ChatGPT')
      end
    end
  end

  context 'with the admin sign-in restrictions', :request_store, :enable_admin_mode do
    let_it_be(:admin) { create(:admin) }

    it 'lists the direct and the iam_ provider' do
      stub_env('IN_MEMORY_APPLICATION_SETTINGS', 'false')
      sign_in(admin)

      visit general_admin_application_settings_path

      within_testid('signin-settings') do
        expect(page).to have_field(type: 'checkbox', with: 'github')
        expect(page).to have_field(type: 'checkbox', with: 'iam_github')
      end
    end
  end
end
