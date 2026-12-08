# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Groups::Analytics::CiCdAnalyticsController, feature_category: :devops_reports do
  let_it_be(:non_member) { create(:user) }
  let_it_be(:guest) { create(:user) }
  let_it_be(:reporter) { create(:user) }
  let_it_be(:group) { create(:group, guests: guest, reporters: reporter) }

  let(:current_user) { reporter }

  before do
    stub_licensed_features(group_ci_cd_analytics_pipelines: true, group_ci_cd_analytics_releases: true)

    sign_in(current_user) if current_user
  end

  def make_request
    get group_analytics_ci_cd_analytics_path(group)
  end

  shared_examples 'returns a 403' do
    it 'responds with a forbidden status' do
      make_request

      expect(response).to have_gitlab_http_status(:forbidden)
    end
  end

  describe 'GET /groups/:group_id/-/analytics/ci_cd' do
    it 'renders the #show page' do
      make_request

      expect(response).to have_gitlab_http_status(:ok)
      expect(response.body).to have_css('#js-group-ci-cd-analytics-app')
    end

    context "when the current user doesn't have access" do
      context 'when the user is a guest' do
        let(:current_user) { guest }

        it_behaves_like 'returns a 403'
      end

      context "when the user doesn't belong to the group" do
        let(:current_user) { non_member }

        it_behaves_like 'returns a 403'
      end

      context "when the user is not signed in" do
        let(:current_user) { nil }

        it 'redirects the user to the login page' do
          make_request

          expect(response).to redirect_to(new_user_session_path)
        end
      end
    end

    context "when the group CI/CD analytics feature isn't licensed" do
      before do
        stub_licensed_features(group_ci_cd_analytics_pipelines: false, group_ci_cd_analytics_releases: false)
      end

      it_behaves_like 'returns a 403'
    end
  end
end
