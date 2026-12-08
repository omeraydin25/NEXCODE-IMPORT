# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Admin::Emails', :clean_gitlab_redis_shared_state, feature_category: :notifications do
  include ExclusiveLeaseHelpers

  before do
    admin = create(:admin)
    sign_in(admin)
    enable_admin_mode!(admin)
  end

  context 'when `send_emails_from_admin_area` feature is not licensed', feature_category: :system_access do
    before do
      stub_licensed_features(send_emails_from_admin_area: false)
      stub_application_setting(usage_ping_enabled: false)
    end

    it 'returns 404' do
      visit admin_email_path

      expect(page.status_code).to eq(404)
    end
  end

  context 'when usage ping is enabled', feature_category: :service_ping do
    before do
      allow(License).to receive(:current).and_return(nil)
      stub_application_setting(usage_ping_enabled: true)
    end

    context 'when feature is activated' do
      before do
        stub_application_setting(usage_ping_features_enabled: true)
      end

      it 'returns 200' do
        visit admin_email_path

        expect(page.status_code).to eq(200)
      end
    end

    context 'when feature is deactivated' do
      before do
        stub_application_setting(usage_ping_features_enabled: false)
      end

      it 'returns 404' do
        visit admin_email_path

        expect(page.status_code).to eq(404)
      end
    end
  end

  context 'when `send_emails_from_admin_area` feature is licensed', :js, feature_category: :system_access do
    let(:rate_limited_alert) do
      'An email notification was recently sent from the admin panel. '\
      'Please wait 10 minutes before attempting to send another message.'
    end

    # `have_button(disabled:)` rather than reading the native property: the submit is a GlButton,
    # which signals unavailability with `aria-disabled`. Capybara's filter knows both forms.
    def expect_submit_button_disabled(disabled)
      within('#admin-emails-form') do
        expect(page).to have_button('Send message', disabled: disabled)
      end
    end

    before do
      stub_licensed_features(send_emails_from_admin_area: true)
    end

    context 'when emails from admin area are not rate limited' do
      it 'does not show the waiting period alert'\
        'and the submit button is in enabled state' do
        visit admin_email_path

        expect(page).to have_no_text(rate_limited_alert)
        expect_submit_button_disabled(false)
      end
    end

    context 'when emails from admin area are rate limited' do
      let(:lease_key) { Admin::EmailService::LEASE_KEY }
      let(:timeout) { Admin::EmailService::DEFAULT_LEASE_TIMEOUT }

      before do
        allow(Gitlab::ExclusiveLease).to receive(:new).and_call_original
        stub_exclusive_lease(lease_key, timeout: timeout)
      end

      it 'shows the waiting period alert'\
        'and the submit button is in disabled state' do
        visit admin_email_path

        expect(page).to have_text(rate_limited_alert)
        expect_submit_button_disabled(true)
      end
    end
  end
end
