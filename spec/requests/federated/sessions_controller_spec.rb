# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Federated::SessionsController, feature_category: :system_access do
  include TermsHelper

  describe 'GET /-/federated/sign_in' do
    before do
      stub_feature_flags(iam_federated_login: true)
      stub_omniauth_setting(enabled: true, providers: [
        Gitlab::Configs.build_options(name: 'github'),
        Gitlab::Configs.build_options(name: 'iam_github')
      ])
      allow(Devise).to receive(:omniauth_providers).and_return([:github, :iam_github])
      allow_next_instance_of(ActionDispatch::Routing::RoutesProxy) do |instance|
        allow(instance).to receive(:user_iam_github_omniauth_authorize_path)
          .and_return('/users/auth/iam_github')
      end
    end

    it 'is served under the dash scope' do
      expect(federated_sign_in_path).to eq('/-/federated/sign_in')
    end

    it 'renders only the iam_ provider buttons and no password form', :aggregate_failures do
      get federated_sign_in_path

      expect(response).to have_gitlab_http_status(:ok)
      expect(response.body).to include('/users/auth/iam_github')
      expect(response.body).not_to include('/users/auth/github')
      expect(response.body).not_to include('user[password]')
    end

    it 'lets the page write a session cookie owned by another cell' do
      get federated_sign_in_path

      expect(Gitlab::Middleware::PreventCrossCellSessionOverwrite.overwrite_allowed?(request.env)).to be(true)
    end

    it 'lets the organization-scoped page write a session cookie owned by another cell' do
      organization = create(:organization)

      get "/o/#{organization.path}/-/federated/sign_in"

      expect(response).to have_gitlab_http_status(:ok)
      expect(Gitlab::Middleware::PreventCrossCellSessionOverwrite.overwrite_allowed?(request.env)).to be(true)
    end

    context 'when terms are enforced' do
      before do
        enforce_terms
      end

      it 'shows the terms notice' do
        get federated_sign_in_path

        expect(response.body).to include(terms_path)
      end
    end

    context 'when every iam_ provider is disabled for sign-in' do
      before do
        stub_application_setting(disabled_oauth_sign_in_sources: ['iam_github'])
      end

      it 'renders no buttons', :aggregate_failures do
        get federated_sign_in_path

        expect(response).to have_gitlab_http_status(:ok)
        expect(response.body).not_to include('/users/auth/iam_github')
        expect(response.body).to include(_('No authentication methods configured.'))
      end
    end

    context 'when the user is signed in' do
      let_it_be(:user) { create(:user) }

      before do
        sign_in(user)
      end

      it 'redirects to the root path' do
        get federated_sign_in_path

        expect(response).to redirect_to(root_path)
      end
    end

    context 'when the iam_federated_login feature flag is disabled' do
      before do
        stub_feature_flags(iam_federated_login: false)
      end

      it 'returns not found and keeps the cross-cell session overwrite off', :aggregate_failures do
        get federated_sign_in_path

        expect(response).to have_gitlab_http_status(:not_found)
        expect(Gitlab::Middleware::PreventCrossCellSessionOverwrite.overwrite_allowed?(request.env)).to be(false)
      end
    end
  end
end
