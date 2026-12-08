# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Identity Verification', :with_trial_types, :js, :with_current_organization, feature_category: :instance_resiliency do
  include IdentityVerificationHelpers

  include_context 'with identity verification sign up'

  before do
    stub_saas_features(identity_verification: true)
    stub_application_setting_enum('email_confirmation_setting', 'hard')
    stub_application_setting(
      require_admin_approval_after_user_signup: false,
      arkose_labs_public_api_key: 'public_key',
      arkose_labs_private_api_key: 'private_key',
      telesign_customer_xid: 'customer_id',
      telesign_api_key: 'private_key'
    )
  end

  let(:user_email) { 'onboardinguser@example.com' }
  let(:new_user) { build(:user, email: user_email) }
  let(:user) { User.find_by_email(user_email) }

  # Flow/risk-agnostic, so exercised once. Empty and invalid-format codes are client-side
  # validations covered by ee/spec/frontend/users/identity_verification/components/email_verification_spec.js.
  shared_examples 'email verification code error handling' do
    before do
      sign_up(flow: :standard, arkose: { risk: :low })
    end

    context 'when the verification code has expired' do
      before do
        travel (Users::EmailVerification::ValidateTokenService::TOKEN_VALID_FOR_MINUTES + 1).minutes
      end

      it 'shows error message',
        quarantine: 'https://gitlab.com/gitlab-org/gitlab/-/issues/449030' do
        verify_code(email_verification_code)

        expect(page).to have_content(s_('IdentityVerification|The code has expired. Send a new code and try again.'))
      end
    end

    context 'when the verification code is incorrect' do
      it 'shows error message' do
        verify_code('000000')

        expect(page).to have_content(
          s_('IdentityVerification|The code is incorrect. Enter it again, or send a new code.')
        )
      end
    end

    context 'when user requests a new code' do
      it 'resends a new code' do
        click_link 'Send a new code'

        expect(page).to have_content(s_('IdentityVerification|A new code has been sent.'))
      end
    end
  end

  shared_examples 'registering a user whose dial code is cost restricted' do
    before do
      stub_application_setting(sms_cost_restricted_dial_codes: [test_phone_number[:dial_code].to_i])

      sign_up(flow: :standard, arkose: { risk: :medium, challenge_shown: true })
    end

    it 'requires a credit card before the phone number can be verified' do
      expect_to_see_identity_verification_page

      verify_email

      send_phone_number_verification_code(solve_arkose_challenge: true)

      expect(page).to have_content(s_('IdentityVerification|Credit card verification'))

      solve_arkose_verify_challenge

      verify_credit_card

      verify_phone_number

      expect_verification_completed

      expect_to_see_dashboard_page
    end
  end

  describe 'Standard flow' do
    before do
      visit new_user_registration_path
    end

    context 'when Arkose is up' do
      it_behaves_like 'registering a user with identity verification when risk is unavailable'
      it_behaves_like 'registering a low risk user with identity verification'
      it_behaves_like 'registering a medium risk user with identity verification'
      it_behaves_like 'registering a high risk user with identity verification'

      it_behaves_like 'registering a user whose dial code is cost restricted'

      it_behaves_like 'email verification code error handling'
    end

    it_behaves_like 'allows the user to complete registration when Arkose is unavailable'
  end

  describe 'user that already went through identity verification' do
    context 'when the user is medium risk but phone verification application setting is turned off' do
      before do
        stub_application_setting(phone_verification_enabled: false)
        visit new_user_registration_path

        sign_up(arkose: { risk: :medium })
      end

      it 'verifies the user with email only' do
        expect_to_see_identity_verification_page

        verify_email

        expect_verification_completed

        expect_to_see_dashboard_page

        user_signs_out

        # even though the phone verification application setting is turned back on
        # when the user logs in next, they will not be asked to do identity verification again
        stub_application_setting(phone_verification_enabled: true)

        gitlab_sign_in(user, password: new_user.password)

        expect_to_see_homepage
      end
    end
  end

  private

  def user_signs_out
    find_by_testid('user-dropdown').click
    click_link 'Sign out'

    expect(page).to have_button(_('Sign in'))
  end
end
