# frozen_string_literal: true

require 'spec_helper'

RSpec.describe NotificationService, :mailer, feature_category: :team_planning do
  include NotificationHelpers

  let(:notification) { described_class.new }

  describe '#unknown_sign_in' do
    let(:user) { create(:user) }
    let(:ip) { '127.0.0.1' }
    let(:country) { 'Germany' }
    let(:city) { 'Frankfurt' }
    let(:request_info) { Struct.new(:country, :city).new(country, city) }
    let(:time) { Time.current }

    subject { notification.unknown_sign_in(user, ip, time, request_info) }

    it 'sends email to the user' do
      expect { subject }.to have_enqueued_email(user, ip, time, { country: country, city: city }, mail: 'unknown_sign_in_email')
    end

    context 'when the user cannot receive notifications' do
      before do
        allow(Ability).to receive(:allowed?).and_call_original
        allow(Ability).to receive(:allowed?).with(user, :receive_notifications).and_return(false)
      end

      it 'does not send the email' do
        expect { subject }.not_to have_enqueued_mail(Notify, :unknown_sign_in_email)
      end
    end
  end

  describe '#two_factor_otp_attempt_failed' do
    let_it_be(:user) { create(:user) }
    let(:ip) { '127.0.0.1' }

    subject { notification.two_factor_otp_attempt_failed(user, ip) }

    it 'sends email to the user' do
      expect { subject }.to have_enqueued_email(user, ip, mail: 'two_factor_otp_attempt_failed_email')
    end

    context 'when the user cannot receive notifications' do
      before do
        allow(Ability).to receive(:allowed?).and_call_original
        allow(Ability).to receive(:allowed?).with(user, :receive_notifications).and_return(false)
      end

      it 'does not send the email' do
        expect { subject }.not_to have_enqueued_mail(Notify, :two_factor_otp_attempt_failed_email)
      end
    end
  end

  describe '#enabled_two_factor' do
    let_it_be(:user) { create(:user) }

    describe 'Passkey' do
      subject { notification.enabled_two_factor(user, :passkey, device_name: 'MacBook Touch ID') }

      it 'sends email to the user' do
        expect { subject }.to have_enqueued_email(user, 'MacBook Touch ID', :passkey, mail: 'enabled_two_factor_webauthn_email')
      end
    end

    describe 'Time-based OTP' do
      subject { notification.enabled_two_factor(user, :otp) }

      it 'sends email to the user' do
        expect { subject }.to have_enqueued_email(user, mail: 'enabled_two_factor_otp_email')
      end

      context 'when the user cannot receive notifications' do
        before do
          allow(Ability).to receive(:allowed?).and_call_original
          allow(Ability).to receive(:allowed?).with(user, :receive_notifications).and_return(false)
        end

        it 'does not send the email' do
          expect { subject }.not_to have_enqueued_mail(Notify, :enabled_two_factor_otp_email)
        end
      end
    end

    describe 'WebAuthn' do
      subject { notification.enabled_two_factor(user, :webauthn, device_name: 'MacBook Touch ID') }

      it 'sends email to the user' do
        expect { subject }.to have_enqueued_email(user, 'MacBook Touch ID', mail: 'enabled_two_factor_webauthn_email')
      end
    end
  end

  describe '#disabled_two_factor' do
    let_it_be(:user) { create(:user) }

    describe 'Two Factor' do
      subject { notification.disabled_two_factor(user) }

      it 'sends email to the user' do
        expect { subject }.to have_enqueued_email(user, mail: 'disabled_two_factor_email')
      end

      context 'when the user cannot receive notifications' do
        before do
          allow(Ability).to receive(:allowed?).and_call_original
          allow(Ability).to receive(:allowed?).with(user, :receive_notifications).and_return(false)
        end

        it 'does not send the email' do
          expect { subject }.not_to have_enqueued_mail(Notify, :disabled_two_factor_email)
        end
      end
    end

    describe 'Passkey' do
      subject { notification.disabled_two_factor(user, :passkey, device_name: 'MacBook Touch ID') }

      it 'sends email to the user' do
        expect { subject }.to have_enqueued_email(user, 'MacBook Touch ID', :passkey, mail: 'disabled_two_factor_webauthn_email')
      end
    end

    describe 'Time-based OTP' do
      subject { notification.disabled_two_factor(user, :otp) }

      it 'sends email to the user' do
        expect { subject }.to have_enqueued_email(user, mail: 'disabled_two_factor_otp_email')
      end
    end

    describe 'WebAuthn' do
      subject { notification.disabled_two_factor(user, :webauthn, device_name: 'MacBook Touch ID') }

      it 'sends email to the user' do
        expect { subject }.to have_enqueued_email(user, 'MacBook Touch ID', mail: 'disabled_two_factor_webauthn_email')
      end
    end
  end

  describe '#new_email_address_added' do
    let_it_be(:user) { create(:user) }
    let_it_be(:email) { create(:email, user: user) }

    subject { notification.new_email_address_added(user, email) }

    it 'sends email to the user' do
      expect { subject }.to have_enqueued_email(user, email, mail: 'new_email_address_added_email')
    end

    context 'when the user cannot receive notifications' do
      before do
        allow(Ability).to receive(:allowed?).and_call_original
        allow(Ability).to receive(:allowed?).with(user, :receive_notifications).and_return(false)
      end

      it 'does not send the email' do
        expect { subject }.not_to have_enqueued_mail(Notify, :new_email_address_added_email)
      end
    end
  end

  describe '#new_instance_access_request' do
    let_it_be(:user) { create(:user, :blocked_pending_approval) }
    let_it_be(:admins) { create_list(:admin, 3, :with_sign_ins) }

    subject { notification.new_instance_access_request(user) }

    before do
      reset_delivered_emails!
      stub_application_setting(require_admin_approval_after_user_signup: true)
      stub_const('User::INSTANCE_ACCESS_REQUEST_APPROVERS_TO_BE_NOTIFIED_LIMIT', 2)
    end

    it 'sends notification only to a maximum of most recently active instance admins, per the limit' do
      most_recently_active_instance_admins = User.admins.active.sort_by(&:current_sign_in_at).last(2)

      subject

      expect_delivery_jobs_count(2)
      most_recently_active_instance_admins.each do |admin|
        expect_enqueud_email(user, admin, mail: "instance_access_request_email")
      end
    end
  end

  describe '#user_admin_rejection' do
    let_it_be(:user) { create(:user, :blocked_pending_approval) }

    before do
      reset_delivered_emails!
    end

    it 'sends the user a rejection email' do
      expect do
        notification.user_admin_rejection(user.name, user.email)
      end.to enqueue_mail_with(Notify, :user_admin_rejection_email, user.name, user.email)
    end
  end

  describe '#user_deactivated' do
    let_it_be(:user) { create(:user) }

    it 'sends the user an email' do
      expect do
        notification.user_deactivated(user.name, user.notification_email_or_default)
      end.to enqueue_mail_with(Notify, :user_deactivated_email, user.name, user.notification_email_or_default)
    end
  end
end
