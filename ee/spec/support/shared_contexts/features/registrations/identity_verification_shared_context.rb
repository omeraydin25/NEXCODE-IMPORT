# frozen_string_literal: true

RSpec.shared_context 'with identity verification sign up' do
  private

  def sign_up(flow: :standard, **opts)
    invite = flow == :invite
    saml = flow == :saml

    if saml
      provider = 'google_oauth2'

      stub_arkose_token_verification(**opts[:arkose]) unless opts[:arkose][:disable]

      mock_auth_hash(provider, 'external_uid', user_email)
      stub_omniauth_setting(block_auto_created_users: false)

      visit new_user_registration_path

      click_button Gitlab::Auth::OAuth::Provider.label_for(provider)
    else
      fill_in_sign_up_form(new_user, invite: invite) do
        solve_arkose_verify_challenge(**opts[:arkose]) unless opts[:arkose][:disable]
      end
    end
  end
end
