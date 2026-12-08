# frozen_string_literal: true

require 'spec_helper'

RSpec.describe OmniauthCallbacksController, feature_category: :system_access do
  include LoginHelpers

  describe 'omniauth' do
    let(:user) { create(:omniauth_user, extern_uid: extern_uid, provider: provider) }
    let(:omniauth_email) { user.email }
    let(:additional_info) { {} }

    before do
      @original_env_config_omniauth_auth = mock_auth_hash(provider.to_s, extern_uid, omniauth_email, additional_info: additional_info)
      stub_omniauth_provider(provider, context: request)
    end

    after do
      Rails.application.env_config['omniauth.auth'] = @original_env_config_omniauth_auth
    end

    context 'when authentication succeeds', :prometheus do
      let(:extern_uid) { 'my-uid' }
      let(:provider) { :github }

      context 'without signed-in user' do
        it 'increments Prometheus counter' do
          expect { post(provider) }.to(
            change do
              Gitlab::Metrics.client
                            .get(:gitlab_omniauth_login_total)
                            &.get(omniauth_provider: 'github', status: 'succeeded')
                            .to_f
            end.by(1)
          )
        end

        it 'creates an authentication audit event' do
          expect { post provider }.to change {
            AuditEventReader.where("details LIKE '%authenticated_with_oauth%'").count
          }.by(1)
        end

        it 'updates the user activity' do
          expect { post provider }.to change { user.reload.last_activity_on }.to(Time.zone.today)
        end
      end

      context 'with signed-in user', :prometheus do
        before do
          sign_in user
        end

        it_behaves_like 'when user has dismissed broadcast messages' do
          let(:post_action) { post provider }
        end

        it 'increments Prometheus counter' do
          expect { post(provider) }.to(
            change do
              Gitlab::Metrics.client
                             .get(:gitlab_omniauth_login_total)
                             &.get(omniauth_provider: 'github', status: 'succeeded')
                             .to_f
            end.by(1)
          )
        end
      end

      it_behaves_like "sets provider_2FA session variable according to bypass_two_factor return value"
    end

    context 'for a deactivated user' do
      let(:provider) { :github }
      let(:extern_uid) { 'my-uid' }

      before do
        user.deactivate!
        post provider
      end

      it 'allows sign in' do
        expect(request.env['warden']).to be_authenticated
      end

      it 'activates the user' do
        expect(user.reload.active?).to be_truthy
      end

      it 'updates the user activity so the user is not immediately deactivated again' do
        expect(user.reload.last_activity_on).to eq(Time.zone.today)
      end

      it 'shows reactivation flash message after logging in' do
        expect(flash[:notice]).to eq('Welcome back! Your account had been deactivated due to inactivity but is now reactivated.')
      end
    end

    context 'when sign in is not valid' do
      let(:provider) { :github }
      let(:extern_uid) { 'my-uid' }

      before do
        allow_next_instance_of(Gitlab::Auth::OAuth::User) do |instance|
          allow(instance).to receive(:valid_sign_in?).and_return(false)
        end

        post provider
      end

      it 'renders omniauth error page' do
        expect(response).to render_template("errors/omniauth_error")
        expect(response).to have_gitlab_http_status(:unprocessable_entity)
      end

      it "does not set provider_2FA in session" do
        expect(session[:provider_2FA]).to be_nil
      end
    end

    context 'when sign in is not valid with a pending IAM login challenge' do
      let(:provider) { :github }
      let(:extern_uid) { 'my-uid' }

      render_views

      before do
        stub_feature_flags(iam_svc_login: true)
        allow(Authn::IamAuthService).to receive(:enabled?).and_return(true)
        session[:login_challenge] = 'a' * 64
        allow_next_instance_of(Gitlab::Auth::OAuth::User) do |instance|
          allow(instance).to receive(:valid_sign_in?).and_return(false)
        end
      end

      it 'keeps the challenge on the Sign in button of the error page' do
        post provider

        expect(response.body).to include(
          %(href="#{ERB::Util.html_escape(new_user_session_path(login_challenge: 'a' * 64))}")
        )
      end
    end

    context 'when the identity provider sends a username that is too long' do
      let(:extern_uid) { 'my-uid' }
      let(:provider) { :github }

      before do
        allow(controller).to receive(:allowed_new_user?).and_raise(Gitlab::Auth::OAuth::User::UsernameTooLongError)
      end

      it 'redirects to the sign-in page with an alert' do
        post provider

        expect(response).to redirect_to(new_user_session_path)
        expect(flash[:alert]).to include('The username provided by your identity provider is too long')
      end

      context 'with a pending IAM login challenge' do
        before do
          stub_feature_flags(iam_svc_login: true)
          allow(Authn::IamAuthService).to receive(:enabled?).and_return(true)
          session[:login_challenge] = 'a' * 64
        end

        it 'keeps the challenge on the sign-in URL' do
          post provider

          expect(response).to redirect_to(new_user_session_path(login_challenge: 'a' * 64))
        end
      end
    end

    context 'when the user is trying to sign-in from restricted country' do
      let(:extern_uid) { 'my-uid' }
      let(:provider) { :github }
      let(:error_message) { "It looks like you are visiting GitLab from Mainland China, Macau, or Hong Kong" }

      before do
        allow(controller).to receive(:allowed_new_user?).and_raise(OmniauthCallbacksController::SignUpFromRestrictedCountyError)

        post provider
      end

      it 'redirects to root path with message' do
        expect(response).to redirect_to new_user_session_path
        expect(flash[:alert]).to include(error_message)
      end
    end

    context 'when the user is on the last sign in attempt' do
      let(:extern_uid) { 'my-uid' }

      before do
        user.update!(failed_attempts: User.maximum_attempts.pred)
        subject.set_response!(ActionDispatch::Response.new)
      end

      context 'when using a form based provider' do
        let(:provider) { :ldap }

        it 'locks the user when sign in fails' do
          allow(subject).to receive(:params).and_return(ActionController::Parameters.new(username: user.username))
          request.env['omniauth.error.strategy'] = OmniAuth::Strategies::LDAP.new(nil)

          subject.send(:failure)

          expect(user.reload).to be_access_locked
        end
      end

      context 'when using a button based provider' do
        let(:provider) { :github }

        it 'does not lock the user when sign in fails' do
          request.env['omniauth.error.strategy'] = OmniAuth::Strategies::GitHub.new(nil)

          subject.send(:failure)

          expect(user.reload).not_to be_access_locked
        end
      end
    end

    context 'when sign in fails', :prometheus do
      include RoutesHelpers

      let(:extern_uid) { 'my-uid' }
      let(:provider) { :saml }

      before do
        request.env['omniauth.error'] = OneLogin::RubySaml::ValidationError.new("Fingerprint mismatch")
        request.env['omniauth.error.strategy'] = OmniAuth::Strategies::SAML.new(nil)
        allow(@routes).to receive(:generate_extras).and_return(['/users/auth/saml/callback', []])
      end

      it 'calls through to the failure handler' do
        ForgeryProtection.with_forgery_protection do
          post :failure
        end

        expect(flash[:alert]).to match(/Fingerprint mismatch/)
      end

      context 'with a pending IAM login challenge' do
        let(:valid_challenge) { 'a' * 64 }

        before do
          stub_feature_flags(iam_svc_login: true)
          allow(Authn::IamAuthService).to receive(:enabled?).and_return(true)
          session[:login_challenge] = valid_challenge
          session[:login_challenge_client_id] = 'test-app'
        end

        it 'keeps the challenge on the sign-in URL, so a retry can still accept it' do
          post :failure

          expect(response).to redirect_to(new_user_session_path(login_challenge: valid_challenge, client_id: 'test-app'))
        end

        context 'when IAM login is not enabled' do
          before do
            stub_feature_flags(iam_svc_login: false)
          end

          it 'redirects to the sign-in page without the challenge' do
            post :failure

            expect(response).to redirect_to(new_user_session_path)
          end
        end
      end

      it 'increments Prometheus counter' do
        ForgeryProtection.with_forgery_protection do
          expect { post :failure }.to(
            change do
              Gitlab::Metrics.client
                             .get(:gitlab_omniauth_login_total)
                             &.get(omniauth_provider: 'saml', status: 'failed')
                             .to_f
            end.by(1)
          )
        end
      end
    end

    context 'when a redirect fragment is provided' do
      let(:provider) { :jwt }
      let(:extern_uid) { 'my-uid' }

      before do
        request.env['omniauth.params'] = { 'redirect_fragment' => 'L101' }
      end

      it_behaves_like 'omniauth sign in that remembers user with two factor disabled'

      context 'when a redirect url is stored' do
        it 'redirects with fragment' do
          post provider, session: { user_return_to: '/fake/url' }

          expect(response).to redirect_to('/fake/url#L101')
        end
      end

      context 'when a redirect url with a fragment is stored' do
        it 'redirects with the new fragment' do
          post provider, session: { user_return_to: '/fake/url#replaceme' }

          expect(response).to redirect_to('/fake/url#L101')
        end
      end

      context 'when no redirect url is stored' do
        it 'does not redirect with the fragment' do
          post provider

          expect(response.redirect?).to be true
          expect(response.location).not_to include('#L101')
        end
      end

      context 'when a user has 2FA enabled' do
        let(:user) { create(:omniauth_user, :two_factor, extern_uid: extern_uid, provider: provider) }

        it_behaves_like 'omniauth sign in that remembers user with two factor enabled'
      end

      context 'when redirect fragment contains special characters' do
        before do
          request.env['omniauth.params'] = { 'redirect_fragment' => 'confirm-merge_request_diff_id-context' }
        end

        it 'redirects with fragment' do
          post provider, session: { user_return_to: '/fake/url' }

          expect(response).to redirect_to('/fake/url#confirm-merge_request_diff_id-context')
        end
      end

      context 'when stored redirect fragment is malicious' do
        let(:malicious_redirect_fragment) { '#code=test_code&' }

        before do
          request.env['omniauth.params'] = { 'redirect_fragment' => malicious_redirect_fragment }
        end

        it 'fails login and redirects to login path' do
          post provider, session: { user_return_to: '/fake/url#replaceme' }

          expect(response.redirect?).to be true
          expect(response).to redirect_to(new_user_session_path)
          expect(flash[:alert]).to match(/Invalid state/)
        end

        context 'when fragment has encoded content' do
          let(:malicious_redirect_fragment) { '#code%3Dtest_code&L90' }

          it 'fails login and redirects to login path' do
            post provider, session: { user_return_to: '/fake/url#replaceme' }

            expect(response.redirect?).to be true
            expect(response).to redirect_to(new_user_session_path)
            expect(flash[:alert]).to match(/Invalid state/)
          end
        end
      end
    end

    context 'with snowplow tracking', :snowplow do
      let(:provider) { 'google_oauth2' }
      let(:extern_uid) { 'my-uid' }

      context 'when sign_in' do
        it 'does not track the event' do
          post provider
          expect_no_snowplow_event(category: described_class.name, action: "#{provider}_sso")
        end
      end

      context 'when sign_up' do
        let(:user) { double(email: generate(:email)) }

        it 'tracks the event' do
          post provider

          expect_snowplow_event(
            category: described_class.name,
            action: "#{provider}_sso",
            user: User.find_by(email: user.email)
          )
        end
      end
    end

    context "when user's identity with untrusted extern_uid" do
      let(:provider) { 'bitbucket' }
      let(:extern_uid) { 'untrusted-uid' }
      let(:omniauth_email) { 'bitbucketuser@example.com' }

      before do
        user.identities.with_extern_uid(provider, extern_uid).update!(trusted_extern_uid: false)
      end

      it 'shows warning when attempting login' do
        post provider

        expect(response).to redirect_to new_user_session_path
        expect(flash[:alert]).to eq('Signing in using your Bitbucket account has been disabled for security reasons. Please sign in to your GitLab account using another authentication method and reconnect to your Bitbucket account.')
      end
    end
  end
end
