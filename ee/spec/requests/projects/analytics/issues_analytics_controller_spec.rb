# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Projects::Analytics::IssuesAnalyticsController, :clean_gitlab_redis_rate_limiting, feature_category: :devops_reports do
  let_it_be(:project) { create(:project, :public) }
  let_it_be(:other_project) { create(:project, :public) }

  def get_chart_data(project: self.project, ip: '1.2.3.4')
    get project_analytics_issues_analytics_path(project, format: :json), env: { 'REMOTE_ADDR' => ip }
  end

  before do
    stub_licensed_features(issues_analytics: true)
    stub_application_setting(issues_analytics_limit: 1)
  end

  context 'when an anonymous user requests the chart data of a public project' do
    it 'returns 429 after the limit' do
      get_chart_data
      expect(response).to have_gitlab_http_status(:ok)

      get_chart_data
      expect(response).to have_gitlab_http_status(:too_many_requests)
    end

    it 'counts each IP address separately' do
      get_chart_data
      get_chart_data(ip: '5.6.7.8')

      expect(response).to have_gitlab_http_status(:ok)
    end

    it 'counts each project separately' do
      get_chart_data
      get_chart_data(project: other_project)

      expect(response).to have_gitlab_http_status(:ok)
    end
  end

  context 'when a signed-in user requests from an IP address that anonymous users have rate limited' do
    it 'counts the user separately' do
      get_chart_data

      login_as(create(:user))
      get_chart_data

      expect(response).to have_gitlab_http_status(:ok)
    end
  end

  context 'when issues_analytics_limit is 0' do
    before do
      stub_application_setting(issues_analytics_limit: 0)
    end

    it 'does not rate limit' do
      2.times { get_chart_data }

      expect(response).to have_gitlab_http_status(:ok)
    end
  end

  context 'when issues_analytics_rate_limit_enforce is disabled' do
    before do
      stub_feature_flags(issues_analytics_rate_limit_enforce: false)
    end

    it 'does not block requests over the limit' do
      2.times { get_chart_data }

      expect(response).to have_gitlab_http_status(:ok)
    end
  end
end
