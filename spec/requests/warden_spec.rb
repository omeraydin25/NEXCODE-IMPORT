# frozen_string_literal: true

require 'spec_helper'

RSpec.describe "Warden", feature_category: :system_access do
  describe "rate limit" do
    include_context 'unique ips sign in limit'
    let(:user) { create(:user) }

    before do
      # Set the rate limit to 1 request per IP address per user.
      stub_application_setting(unique_ips_limit_per_user: 1)
      sign_in(user)
    end

    it 'limits the number of requests that can be made from a single IP address per user' do
      change_ip('ip1')
      get user_path(user)
      expect(response).to be_successful

      change_ip('ip2')
      get user_path(user)
      expect(response).to be_forbidden
    end
  end

  describe 'destroyed sessions', :clean_gitlab_redis_sessions do
    include SessionHelpers

    let_it_be_with_reload(:user) { create(:user) }

    def current_session_id
      Rack::Session::SessionId.new(cookies[Gitlab::Application.config.session_options[:key]])
    end

    def session_key(session_id)
      "#{Gitlab::Redis::Sessions::SESSION_NAMESPACE}:#{session_id.private_id}"
    end

    before do
      sign_in(user)
      get user_path(user)
    end

    it 'does not restore a session that was destroyed while a request was using it', :aggregate_failures do
      session_id = current_session_id

      allow_next_instance_of(UsersController) do |controller|
        allow(controller).to receive(:show).and_wrap_original do |show|
          ActiveSession.destroy_session(user, session_id.private_id)
          controller.session[:changed_after_destroy] = true
          show.call
        end
      end

      get user_path(user)

      expect(get_session_keys).not_to include(session_key(session_id))

      get user_settings_profile_path

      expect(response).to redirect_to(new_user_session_path)
    end

    it 'gives a user who signs out a new session', :aggregate_failures do
      old_session_id = current_session_id

      post destroy_user_session_path

      expect(response).to redirect_to(new_user_session_path)
      expect(current_session_id.private_id).not_to eq(old_session_id.private_id)
      expect(get_session_keys).to contain_exactly(session_key(current_session_id))
    end

    it 'moves what a request stores after signing the user out to a new session', :aggregate_failures do
      old_session_id = current_session_id
      user.deactivate!

      get user_path(user)

      expect(response).to redirect_to(new_user_session_path)

      follow_redirect!

      expect(flash[:alert]).to eq(
        'Your account has been deactivated by your administrator. Please log back in to reactivate your account.'
      )
      expect(current_session_id.private_id).not_to eq(old_session_id.private_id)
      expect(get_session_keys).to contain_exactly(session_key(current_session_id))
    end

    it 'keeps the return path of an OIDC re-authentication in the new session', :aggregate_failures do
      application = create(:oauth_application, redirect_uri: 'https://example.com/oauth/callback', scopes: 'openid')
      authorization_params = {
        client_id: application.uid,
        response_type: 'code',
        redirect_uri: application.redirect_uri,
        scope: 'openid'
      }
      old_session_id = current_session_id

      get oauth_authorization_path, params: authorization_params.merge(prompt: 'login')

      expect(response).to redirect_to(new_user_session_path)
      expect(current_session_id.private_id).not_to eq(old_session_id.private_id)
      expect(get_session_keys).to contain_exactly(session_key(current_session_id))

      post user_session_path, params: { user: { login: user.username, password: user.password } }

      expect(response).to redirect_to(oauth_authorization_path(authorization_params))
    end
  end
end
