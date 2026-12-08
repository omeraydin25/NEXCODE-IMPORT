# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Dashboard Duo home', feature_category: :navigation do
  let_it_be(:user) { create(:user, dashboard: :duo_home) }

  # Stub the gate, not the ability: a real Duo entitlement makes the AI panel call CustomersDot.
  def stub_duo_home_available(controller_class)
    allow_next_instance_of(controller_class) do |controller|
      allow(controller).to receive(:helpers).and_wrap_original do |original|
        original.call.tap do |helpers_proxy|
          allow(helpers_proxy).to receive(:duo_home_available?).and_return(true)
        end
      end
    end
  end

  before do
    sign_in(user)
  end

  describe 'GET /dashboard/duo_home' do
    context 'when the page is available' do
      before do
        stub_duo_home_available(DashboardController)
      end

      it 'returns success and renders the app mount node' do
        get duo_home_dashboard_path

        expect(response).to have_gitlab_http_status(:ok)
        expect(response.body).to have_css('#js-duo-home-app')
      end
    end

    context 'when the feature flag is disabled' do
      before do
        stub_feature_flags(sdlc_duo_home: false)
        # Agentic Duo access stays open, so the flag is the only closed gate. The 404 page has no AI panel.
        allow(::Ability).to receive(:allowed?).and_call_original
        allow(::Ability).to receive(:allowed?).with(user, :access_duo_agentic_chat).and_return(true)
      end

      it 'returns not found' do
        get duo_home_dashboard_path

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end

    context 'when the user has no Duo access' do
      it 'returns not found' do
        get duo_home_dashboard_path

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end
  end

  describe 'GET / with the duo_home dashboard preference' do
    context 'when the page is available' do
      before do
        stub_duo_home_available(RootController)
      end

      it 'redirects to the Duo home page' do
        get root_path

        expect(response).to redirect_to(duo_home_dashboard_path)
      end
    end

    context 'when the user has no Duo access' do
      it 'falls through to the default root page' do
        get root_path

        expect(response).to have_gitlab_http_status(:ok)
        expect(response).not_to redirect_to(duo_home_dashboard_path)
      end
    end
  end
end
