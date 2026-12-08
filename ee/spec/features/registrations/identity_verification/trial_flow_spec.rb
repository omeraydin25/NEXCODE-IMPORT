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

  describe 'Trial flow with unified registration', :saas do
    before do
      stub_saas_features(onboarding: true)

      visit new_trial_registration_path
    end

    it 'serves the trial identity verification page within the unified two-panel layout' do
      sign_up(flow: :trial, arkose: { risk: :low })

      expect_to_see_identity_verification_page

      expect(page).to have_css('.registration-marketing-panel-illustration')
    end
  end

  describe 'Trial flow', :saas do
    before do
      visit new_trial_registration_path
    end

    context 'when Arkose is up' do
      it_behaves_like 'registering a user with identity verification when risk is unavailable', flow: :trial
      it_behaves_like 'registering a low risk user with identity verification', flow: :trial
      it_behaves_like 'registering a medium risk user with identity verification', flow: :trial
      it_behaves_like 'registering a high risk user with identity verification', flow: :trial
    end

    it_behaves_like 'allows the user to complete registration when Arkose is unavailable', flow: :trial
  end
end
