# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Service sign-in', feature_category: :system_access do
  include LoginHelpers

  let(:user) { create(:user, :with_namespace, username: 'foo') }

  before do
    sign_in(user)
  end

  context 'when an identity does not exist' do
    before do
      allow(Devise).to receive_messages(omniauth_configs: { google_oauth2: {} })
    end

    it 'allows the user to connect' do
      get profile_two_factor_auth_path

      expect(response.body).to include('Connect Google')
      expect(response.body).to include('/users/auth/google_oauth2')
    end
  end

  context 'when an identity already exists' do
    before do
      stub_omniauth_setting(enabled: true, providers: [
        Gitlab::Configs.build_options(name: 'google_oauth2'),
        Gitlab::Configs.build_options(name: 'saml')
      ])

      allow(Devise).to receive(:omniauth_providers).and_return([:google_oauth2, :saml])

      create(:identity, user: user, provider: :google_oauth2)
      create(:identity, user: user, provider: :saml)
    end

    it 'allows the user to disconnect when there is an existing identity' do
      get profile_two_factor_auth_path

      expect(response.body).to include('Disconnect Google')
      expect(response.body).to include('/-/profile/account/unlink?provider=google_oauth2')
    end

    it 'shows active for a provider that is not allowed to unlink' do
      get profile_two_factor_auth_path

      expect(response.body).to include('Saml')
      expect(response.body).to include('Active')
    end

    context "with federated identities" do
      before do
        stub_feature_flags(iam_federated_login: true)
        stub_omniauth_setting(enabled: true, providers: [
          Gitlab::Configs.build_options(name: 'iam_github')
        ])
        allow(Devise).to receive(:omniauth_providers).and_return([:github, :iam_github])
        allow_next_instance_of(ActionDispatch::Routing::RoutesProxy) do |instance|
          allow(instance).to receive(:user_iam_github_omniauth_authorize_path)
            .and_return('/users/auth/iam_github')
        end
      end

      it 'allows the user to connect' do
        get profile_two_factor_auth_path
        expect(response.body).to include('Connect GitHub')
        expect(response.body).to include('/users/auth/iam_github')
      end

      it 'allows the user to disconnect' do
        create(:identity, user: user, provider: :github)

        get profile_two_factor_auth_path
        expect(response.body).to include('Disconnect GitHub')
        expect(response.body).to include('/-/profile/account/unlink?provider=iam_github')
      end

      context 'when github is configured and disabled for sign-in' do
        before do
          stub_omniauth_setting(enabled: true, providers: [
            Gitlab::Configs.build_options(name: 'github'),
            Gitlab::Configs.build_options(name: 'iam_github')
          ])
          stub_feature_flags(federated_oidc_rollout_github: false)
          stub_application_setting(disabled_oauth_sign_in_sources: ['github'])
          create(:identity, user: user, provider: :github)
        end

        it 'shows one GitHub entry that keeps the Disconnect link', :aggregate_failures do
          get profile_two_factor_auth_path

          expect(response.body.scan('/-/profile/account/unlink?provider=').size).to eq(1)
          expect(response.body).to include('Disconnect GitHub')
          expect(response.body).not_to include('Connect GitHub')
        end
      end
    end
  end
end
