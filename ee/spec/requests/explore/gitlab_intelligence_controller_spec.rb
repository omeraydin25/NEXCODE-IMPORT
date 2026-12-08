# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Explore::GitlabIntelligenceController, :with_current_organization,
  feature_category: :custom_dashboards_foundation do
  let_it_be(:user) { create(:user) }

  describe 'GET #index' do
    subject(:request) { get explore_gitlab_intelligence_path }

    context 'when user is signed in' do
      before do
        sign_in(user)
      end

      it 'responds with 200' do
        request

        expect(response).to have_gitlab_http_status(:ok)
      end

      it 'responds with 200 for a path inside the space' do
        get explore_gitlab_intelligence_path(vueroute: 'dora_metrics')

        expect(response).to have_gitlab_http_status(:ok)
      end

      context 'when the explore_gitlab_intelligence feature flag is disabled' do
        before do
          stub_feature_flags(explore_gitlab_intelligence: false)
        end

        it 'responds with 404' do
          request

          expect(response).to have_gitlab_http_status(:not_found)
        end
      end

      context 'when the explore_gitlab_intelligence feature flag is enabled for another user' do
        before do
          stub_feature_flags(explore_gitlab_intelligence: create(:user))
        end

        it 'responds with 404' do
          request

          expect(response).to have_gitlab_http_status(:not_found)
        end
      end
    end

    context 'when user is not signed in' do
      it 'redirects to login page' do
        request

        expect(response).to redirect_to(new_user_session_path)
      end
    end
  end
end
