# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Profiles::EmailsController, feature_category: :user_profile do
  let(:user) { create(:user, :unconfirmed, :with_namespace) }

  before do
    stub_application_setting_enum('email_confirmation_setting', 'soft')
    sign_in(user)
  end

  context 'when an unconfirmed user must set up 2FA' do
    let_it_be_with_reload(:user) { create(:user, :unconfirmed, :with_namespace) }

    before_all do
      create(:group, require_two_factor_authentication: true, two_factor_grace_period: 0, developers: user)
    end

    describe 'GET /-/profile/two_factor_auth' do
      it 'redirects to the emails page, which renders without looping', :aggregate_failures do
        get profile_two_factor_auth_path

        expect(response).to redirect_to(profile_emails_path)

        follow_redirect!

        expect(response).to have_gitlab_http_status(:ok)
      end
    end

    describe 'GET /-/profile/emails' do
      it 'renders the page instead of redirecting to 2FA setup' do
        get profile_emails_path

        expect(response).to have_gitlab_http_status(:ok)
      end
    end

    describe 'POST /-/profile/emails' do
      it 'does not add the email and redirects to 2FA setup', :aggregate_failures do
        expect { post profile_emails_path, params: { email: { email: 'new@example.com' } } }
          .not_to change { user.emails.count }

        expect(response).to redirect_to(profile_two_factor_auth_path)
      end
    end

    describe 'PUT /-/profile/emails/:id/resend_confirmation_instructions' do
      let!(:email) { create(:email, user: user) }

      it 'does not resend the confirmation email and redirects to 2FA setup', :aggregate_failures do
        expect { put resend_confirmation_instructions_profile_email_path(email) }
        .not_to have_enqueued_mail(DeviseMailer, :confirmation_instructions)

        expect(response).to redirect_to(profile_two_factor_auth_path)
      end
    end

    describe 'DELETE /-/profile/emails/:id' do
      let!(:email) { create(:email, user: user) }

      it 'redirects to 2FA setup and keeps the email', :aggregate_failures do
        expect { delete profile_email_path(email) }.not_to change { Email.count }

        expect(response).to redirect_to(profile_two_factor_auth_path)
      end
    end
  end

  context 'when an unconfirmed user has no 2FA requirement' do
    it 'renders the emails page' do
      get profile_emails_path

      expect(response).to have_gitlab_http_status(:ok)
    end
  end

  context 'when a user with a verified primary email must set up 2FA' do
    let_it_be_with_reload(:user) { create(:user, :with_namespace) }

    before_all do
      create(:group, require_two_factor_authentication: true, two_factor_grace_period: 0, developers: user)
    end

    it 'redirects to 2FA setup' do
      get profile_emails_path

      expect(response).to redirect_to(profile_two_factor_auth_path)
    end
  end

  context 'when a confirmed user sends confirmation emails' do
    let_it_be(:user) { create(:user) }

    around do |example|
      perform_enqueued_jobs do
        example.run
      end
    end

    shared_examples_for 'respects the rate limit' do
      context 'when the rate limit is exceeded' do
        before do
          allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?)
            .with(action, scope: anything).and_return(true)
        end

        it 'does not send any email' do
          expect { subject }.not_to change { ActionMailer::Base.deliveries.size }
        end

        it 'displays an alert' do
          subject

          expect(response).to have_gitlab_http_status(:redirect)
          expect(flash[:alert]).to eq(_('This endpoint has been requested too many times. Try again later.'))
        end
      end
    end

    describe 'POST /-/profile/emails' do
      let(:email) { 'add_email@example.com' }
      let(:params) { { email: { email: email } } }

      subject(:add_email) { post profile_emails_path, params: params }

      it 'sends an email confirmation' do
        expect { add_email }.to change { ActionMailer::Base.deliveries.size }
      end

      context 'when email address is invalid' do
        let(:email) { 'invalid@@example.com' }

        it 'does not send an email confirmation' do
          expect { add_email }.not_to change { ActionMailer::Base.deliveries.size }
        end
      end

      it_behaves_like 'respects the rate limit' do
        let(:action) { :profile_add_new_email }
      end
    end

    describe 'PUT /-/profile/emails/:id/resend_confirmation_instructions' do
      let_it_be(:email) do
        travel_to(5.minutes.ago) do
          create(:email, user: user)
        end
      end

      let(:email_id) { email.id }

      subject(:resend_confirmation) { put resend_confirmation_instructions_profile_email_path(email_id) }

      it 'resends an email confirmation' do
        expect { resend_confirmation }.to change { ActionMailer::Base.deliveries.size }

        expect(ActionMailer::Base.deliveries.last.to).to eq [email.email]
        expect(ActionMailer::Base.deliveries.last.subject).to match 'Confirmation instructions'
      end

      context 'when the email does not exist' do
        let(:email_id) { non_existing_record_id }

        it 'does not send an email confirmation' do
          expect { resend_confirmation }.not_to change { ActionMailer::Base.deliveries.size }
        end
      end

      it_behaves_like 'respects the rate limit' do
        let(:action) { :profile_resend_email_confirmation }
      end
    end
  end
end
