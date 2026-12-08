# frozen_string_literal: true

require 'spec_helper'

RSpec.describe OmniauthCallbacksController, feature_category: :system_access do
  include LoginHelpers

  describe '.alias_provider_action' do
    let(:controller_class) do
      Class.new(described_class) do
        def openid_connect
          :ce
        end

        def handle_omniauth
          :generic
        end
      end
    end

    it 'runs a canonical action defined after the iam_ action' do
      controller_class.alias_provider_action(:iam_late_provider)
      controller_class.define_method(:late_provider) { :late }

      expect(controller_class.new.iam_late_provider).to eq(:late)
    end

    it 'falls back to handle_omniauth when the provider has no action' do
      controller_class.alias_provider_action(:iam_unknown_provider)

      expect(controller_class.new.iam_unknown_provider).to eq(:generic)
    end

    it 'runs an override prepended after the iam_ action is defined' do
      controller_class.alias_provider_action(:iam_openid_connect)
      ee_override = Module.new do
        def openid_connect
          :ee
        end
      end
      controller_class.prepend(ee_override)

      expect(controller_class.new.iam_openid_connect).to eq(:ee)
    end
  end

  describe 'IAM federated authentication', :aggregate_failures do
    let(:extern_uid) { 'iam-uid-123' }
    let(:iam_provider) { :iam_github }
    let(:canonical_provider) { 'github' }
    let(:additional_info) { {} }

    before do
      stub_feature_flags(iam_federated_login: true)
      stub_omniauth_setting(
        allow_single_sign_on: [canonical_provider],
        block_auto_created_users: false
      )
      mock_auth_hash(iam_provider, extern_uid, 'iam-user@example.com', additional_info: additional_info)
      stub_omniauth_provider(iam_provider, context: request)
      prepare_provider_route(iam_provider)
    end

    after do
      Rails.application.env_config['omniauth.auth'] = @original_env_config_omniauth_auth
    end

    describe 'login via IAM provider' do
      it 'authenticates the user and stores the identity under the canonical provider name' do
        post iam_provider

        expect(request.env['warden']).to be_authenticated

        identity = Identity.find_by(extern_uid: extern_uid)
        expect(identity).not_to be_nil
        expect(identity.provider).to eq(canonical_provider)
      end

      it 'does not store the identity under the iam_ prefixed provider name' do
        post iam_provider

        expect(Identity.where(extern_uid: extern_uid, provider: iam_provider.to_s)).not_to exist
      end

      context 'when github is disabled for sign-in' do
        before do
          stub_application_setting(disabled_oauth_sign_in_sources: [canonical_provider])
        end

        it 'still signs the user in through the iam_ provider' do
          post iam_provider

          expect(request.env['warden']).to be_authenticated
        end
      end

      context 'when the iam_ provider is disabled for sign-in' do
        before do
          stub_application_setting(disabled_oauth_sign_in_sources: [iam_provider.to_s])
        end

        it 'refuses the sign-in' do
          post iam_provider

          expect(request.env['warden']).not_to be_authenticated
          expect(flash[:alert]).to end_with('has been disabled')
        end
      end
    end

    describe 'omniauth rules configured with the canonical provider name only' do
      context 'with allow_single_sign_on' do
        it 'creates the account from the iam_ sign-in' do
          expect { post iam_provider }.to change { User.count }.by(1)

          expect(request.env['warden']).to be_authenticated
        end

        context 'when the canonical provider is not listed' do
          before do
            stub_omniauth_setting(allow_single_sign_on: [], block_auto_created_users: false)
          end

          it 'creates no account' do
            expect { post iam_provider }.not_to change { User.count }

            expect(request.env['warden']).not_to be_authenticated
          end
        end
      end

      context 'with auto_link_user' do
        let!(:user) { create(:user, email: 'iam-user@example.com') }

        before do
          stub_omniauth_setting(allow_single_sign_on: [], auto_link_user: [canonical_provider])
        end

        it 'links the iam_ sign-in to the user with the same email' do
          expect { post iam_provider }.to change { user.reload.identities.count }.by(1)

          expect(request.env['warden'].user).to eq(user)
          expect(user.identities.first.provider).to eq(canonical_provider)
        end
      end

      context 'with external_providers' do
        before do
          stub_omniauth_setting(external_providers: [canonical_provider])
        end

        it 'marks the user created from the iam_ sign-in as external' do
          post iam_provider

          expect(Identity.find_by(extern_uid: extern_uid).user).to be_external
        end

        context 'when the canonical provider is not listed' do
          before do
            stub_omniauth_setting(external_providers: [])
          end

          it 'keeps the user created from the iam_ sign-in internal' do
            post iam_provider

            expect(Identity.find_by(extern_uid: extern_uid).user).not_to be_external
          end
        end
      end

      context 'with allow_bypass_two_factor' do
        let!(:user) do
          create(:omniauth_user, :two_factor, extern_uid: extern_uid, provider: canonical_provider)
        end

        context 'when the canonical provider is listed' do
          before do
            stub_omniauth_setting(allow_bypass_two_factor: [canonical_provider])
          end

          it 'skips the second factor for the iam_ sign-in' do
            post iam_provider

            expect(request.env['warden'].user).to eq(user)
            expect(session[:provider_2FA]).to be(true)
          end
        end

        context 'when the canonical provider is not listed' do
          before do
            stub_omniauth_setting(allow_bypass_two_factor: [])
          end

          it 'asks for the second factor' do
            post iam_provider

            expect(response).to render_template('devise/sessions/two_factor')
            expect(request.env['warden']).not_to be_authenticated
          end
        end
      end
    end

    describe 'canonical action for the iam_ provider' do
      context 'with iam_salesforce' do
        let(:iam_provider) { :iam_salesforce }
        let(:canonical_provider) { 'salesforce' }

        where(:raw_info) do
          [
            [{ 'email_verified' => false }],
            [{}]
          ]
        end

        with_them do
          let(:additional_info) { { extra: { raw_info: raw_info } } }

          it 'refuses the unverified email and creates no account' do
            expect { post iam_provider }.not_to change { User.count }

            expect(request.env['warden']).not_to be_authenticated
            expect(response).to redirect_to(new_user_session_path)
            expect(flash[:alert]).to eq('Email not verified. Please verify your email in Salesforce.')
          end
        end

        context 'with a verified email' do
          let(:additional_info) { { extra: { raw_info: { 'email_verified' => true } } } }

          it 'signs the user in' do
            post iam_provider

            expect(request.env['warden']).to be_authenticated
          end
        end

        context "with email_verified set to the string 'true'" do
          let(:additional_info) { { extra: { 'email_verified' => 'true' } } }

          it 'refuses the sign-in' do
            expect { post iam_provider }.not_to change { User.count }

            expect(flash[:alert]).to eq('Email not verified. Please verify your email in Salesforce.')
          end
        end
      end

      context 'with iam_chatgpt' do
        let(:iam_provider) { :iam_chatgpt }
        let(:canonical_provider) { 'chatgpt' }
        let!(:user) { create(:user, email: 'iam-user@example.com') }

        before do
          stub_omniauth_setting(auto_link_user: [canonical_provider])
        end

        context 'with a verified email' do
          let(:additional_info) { { extra: { raw_info: { 'email_verified' => true } } } }

          it 'links the existing user by email and signs in' do
            post iam_provider

            expect(request.env['warden']).to be_authenticated
            expect(user.identities.find_by(provider: canonical_provider, extern_uid: extern_uid)).to be_present
          end
        end

        context 'without a verified email' do
          let(:additional_info) { { extra: { raw_info: { 'email_verified' => false } } } }

          it 'refuses the sign-in and links no identity' do
            expect { post iam_provider }.not_to change { Identity.count }

            expect(request.env['warden']).not_to be_authenticated
            expect(flash[:alert]).to eq('Email not verified. Please verify your email in your ChatGPT account.')
          end
        end
      end

      context 'with iam_github and preferred_username but no email claim' do
        let(:additional_info) { { info: { email: nil, nickname: 'iam-octocat' } } }

        it 'creates the user with the placeholder email address' do
          post iam_provider

          expect(request.env['warden']).to be_authenticated
          expect(Identity.find_by(extern_uid: extern_uid).user.email)
            .to eq('temp-email-for-oauth-iam-octocat@gitlab.localhost')
        end
      end
    end

    describe 'strategy refusal while iam_federated_login is disabled' do
      before do
        stub_feature_flags(iam_federated_login: false)
        stub_omniauth_failure(
          OmniAuth::Strategies::CellsAwareOpenidConnect.new(nil, name: iam_provider.to_s),
          OmniAuth::Strategies::CellsAwareOpenidConnect::SIGNIN_DISABLED_ERROR
        )
        allow(@routes).to receive(:generate_extras).and_return(["/users/auth/#{iam_provider}/callback", []])
      end

      it 'ends on the disabled-provider error' do
        post :failure

        expect(response).to redirect_to(new_user_session_path)
        expect(flash[:alert]).to end_with('has been disabled')
      end

      context 'when a signed-in user links the provider' do
        before do
          sign_in(create(:user))
        end

        it 'returns to the profile page with the disabled-provider error' do
          post :failure

          expect(response).to redirect_to(profile_two_factor_auth_path)
          expect(flash[:alert]).to end_with('has been disabled')
        end
      end

      context 'when an admin re-authenticates for admin mode' do
        include_context 'custom session'

        before do
          sign_in(create(:admin))
          subject.current_user_mode.request_admin_mode!
        end

        it 'returns to the admin sign-in page with the disabled-provider error' do
          post :failure

          expect(response).to redirect_to(new_admin_session_path)
          expect(flash[:alert]).to end_with('has been disabled')
        end
      end
    end

    describe 'account linking via IAM provider' do
      let(:user) { create(:user) }

      before do
        sign_in(user)
      end

      it 'links the identity under the canonical provider name' do
        expect { post iam_provider }.to change { user.reload.identities.count }.by(1)

        identity = user.identities.find_by(extern_uid: extern_uid)
        expect(identity).not_to be_nil
        expect(identity.provider).to eq(canonical_provider)
      end

      context 'when the user already has a linked identity for the canonical provider' do
        before do
          user.identities.create!(provider: canonical_provider, extern_uid: extern_uid)
        end

        it 'does not create a duplicate identity' do
          expect { post iam_provider }.not_to change { user.reload.identities.count }

          expect(user.identities.where(provider: canonical_provider, extern_uid: extern_uid).count).to eq(1)
        end
      end
    end
  end
end
