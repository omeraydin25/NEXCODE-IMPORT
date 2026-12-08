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

  describe 'SAML flow' do
    around do |example|
      with_omniauth_full_host { example.run }
    end

    context 'when Arkose is up' do
      let(:arkose_token_verification_response) { { session_risk: { risk_band: risk.capitalize } } }

      it_behaves_like 'registering a user with identity verification when risk is unavailable', flow: :saml
      it_behaves_like 'registering a low risk user with identity verification', flow: :saml
      it_behaves_like 'registering a medium risk user with identity verification', flow: :saml
      it_behaves_like 'registering a high risk user with identity verification', flow: :saml
    end

    it_behaves_like 'allows the user to complete registration when Arkose is unavailable', flow: :saml
  end
end
