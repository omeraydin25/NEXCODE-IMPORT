# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Explore::AnalyticsDashboardsController, :with_current_organization,
  feature_category: :custom_dashboards_foundation do
  let_it_be(:user) { create(:user) }

  let(:current_user) { user }

  shared_examples 'basic get requests' do
    let(:path) do
      explore_analytics_dashboards_path
    end

    context 'when user is signed in' do
      before do
        sign_in(current_user)
      end

      context 'with FF `explore_analytics_dashboards`' do
        before do
          stub_feature_flags(explore_analytics_dashboards: true)
        end

        it 'responds with 200' do
          get path

          expect(response).to have_gitlab_http_status(:ok)
        end

        it 'pushes the custom_dashboard_storage feature flag' do
          get path

          expect(response.body).to have_pushed_frontend_feature_flags(customDashboardStorage: true)
        end

        context 'when the custom_dashboard_storage feature flag is disabled' do
          before do
            stub_feature_flags(custom_dashboard_storage: false)
          end

          it 'pushes the disabled custom_dashboard_storage feature flag' do
            get path

            expect(response.body).to have_pushed_frontend_feature_flags(customDashboardStorage: false)
          end
        end

        it 'pushes the analytics_dashboard_themes feature flag' do
          get path

          expect(response.body).to have_pushed_frontend_feature_flags(analyticsDashboardThemes: true)
        end

        context 'when the analytics_dashboard_themes feature flag is disabled' do
          before do
            stub_feature_flags(analytics_dashboard_themes: false)
          end

          it 'pushes the disabled analytics_dashboard_themes feature flag' do
            get path

            expect(response.body).to have_pushed_frontend_feature_flags(analyticsDashboardThemes: false)
          end
        end

        it 'pushes the explore_dashboards_organization_scope feature flag' do
          get path

          expect(response.body).to have_pushed_frontend_feature_flags(exploreDashboardsOrganizationScope: true)
        end

        context 'when the explore_dashboards_organization_scope feature flag is disabled' do
          before do
            stub_feature_flags(explore_dashboards_organization_scope: false)
          end

          it 'pushes the disabled explore_dashboards_organization_scope feature flag' do
            get path

            expect(response.body).to have_pushed_frontend_feature_flags(exploreDashboardsOrganizationScope: false)
          end
        end
      end

      context 'without FF `explore_analytics_dashboards`' do
        before do
          stub_feature_flags(explore_analytics_dashboards: false)
        end

        it 'responds with 404' do
          get path

          expect(response).to have_gitlab_http_status(:not_found)
        end
      end
    end

    context 'when user is not signed in' do
      it 'redirects to login page' do
        get path

        expect(response).to redirect_to(new_user_session_path)
      end
    end
  end

  describe 'GET #index' do
    it_behaves_like 'basic get requests', :index
  end
end
