# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Groups::Analytics::RepositoryAnalyticsController, feature_category: :devops_reports do
  let_it_be(:current_user) { create(:user) }
  let_it_be(:group) { create(:group) }
  let_it_be(:feature_name) { :group_repository_analytics }

  before do
    sign_in(current_user)

    stub_licensed_features(feature_name => true)
  end

  describe 'GET /groups/:group_id/-/analytics/repository_analytics', :snowplow do
    subject(:request_show) { get group_analytics_repository_analytics_path(group) }

    before_all do
      group.add_reporter(current_user)
    end

    it 'responds with success' do
      request_show

      expect(response).to have_gitlab_http_status(:success)
    end

    it 'tracks a pageview event in snowplow' do
      request_show

      expect_snowplow_event(
        category: 'Groups::Analytics::RepositoryAnalyticsController',
        action: 'show',
        label: 'group_id',
        value: group.id,
        namespace: group,
        user: current_user
      )
    end

    context 'when requesting a redirected path' do
      let(:redirect_route) { group.redirect_routes.create!(path: 'old-path') }

      it 'redirects to the canonical path', :aggregate_failures do
        get "/groups/#{redirect_route.path}/-/analytics/repository_analytics"

        expect(response).to redirect_to(group_analytics_repository_analytics_path(group))
        expect(flash[:notice]).to match(/Please update any links and bookmarks/)
      end
    end

    context 'when license is missing' do
      before do
        stub_licensed_features(feature_name => false)
      end

      it 'responds with forbidden' do
        request_show

        expect(response).to have_gitlab_http_status(:forbidden)
      end
    end

    context 'when the user has no access to the group' do
      before do
        current_user.group_members.delete_all
      end

      it 'responds with forbidden' do
        request_show

        expect(response).to have_gitlab_http_status(:forbidden)
      end

      context 'when the user is an auditor' do
        let(:current_user) { create(:user, :auditor) }

        it 'responds with success' do
          request_show

          expect(response).to have_gitlab_http_status(:success)
        end
      end
    end
  end
end
