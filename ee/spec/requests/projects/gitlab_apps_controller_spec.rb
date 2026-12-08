# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Projects::GitlabAppsController, feature_category: :team_planning do
  include ContentSecurityPolicyHelpers

  let_it_be(:group) { create(:group) }
  let_it_be(:project) { create(:project, :repository, group: group) }
  let_it_be(:user) { create(:user, developer_of: project) }
  let_it_be(:pipeline) { create(:ci_pipeline, project: project) }

  let(:app_id) { 'planner' }
  let(:params) { { pipeline_id: pipeline.id } }

  subject(:get_app) { get project_gitlab_app_path(project, app_id, params) }

  before do
    stub_const('Gitlab::Apps::APPS', [
      Gitlab::Apps::App.new(id: 'planner', title: 'GitLab Planner', icon: 'planning',
        url: 'https://planner.example.com/app/?theme=dark', mount_points: %i[pipeline])
    ])
    sign_in(user)
  end

  def iframe_src
    Nokogiri::HTML(response.body).at_css('[data-testid="gitlab-app-iframe"]')['src']
  end

  it 'frames the app with the pipeline context' do
    get_app

    expect(response).to have_gitlab_http_status(:ok)
    expect(iframe_src).to eq("https://planner.example.com/app/?gl_pipeline_id=#{pipeline.id}" \
      "&gl_project_path=#{CGI.escape(project.full_path)}&theme=dark")
  end

  it 'opens the app in a new tab without exposing the opener' do
    get_app

    link = Nokogiri::HTML(response.body).at_css(%(a[href="#{iframe_src}"]))

    expect(link['target']).to eq('_blank')
    expect(link['rel']).to eq('noopener noreferrer')
  end

  it 'allows the app origin to be framed' do
    get_app

    expect(response.headers['Content-Security-Policy']).to match(%r{frame-src [^;]*https://planner\.example\.com})
  end

  context 'when the Content Security Policy is disabled' do
    before do
      stub_csp_for_controller(described_class)
    end

    it 'does not send a Content Security Policy' do
      get_app

      expect(response.headers['Content-Security-Policy']).to be_blank
    end
  end

  context 'without a pipeline' do
    let(:params) { {} }

    it 'frames the app with the project context only' do
      get_app

      expect(iframe_src).to eq(
        "https://planner.example.com/app/?gl_project_path=#{CGI.escape(project.full_path)}&theme=dark")
    end
  end

  context 'when the pipeline belongs to another project' do
    let(:params) { { pipeline_id: create(:ci_pipeline).id } }

    it 'returns 404' do
      get_app

      expect(response).to have_gitlab_http_status(:not_found)
    end
  end

  context 'when the user can see the project but not its pipelines' do
    let_it_be(:public_project) { create(:project, :public, :builds_private, group: create(:group, :public)) }
    let_it_be(:public_pipeline) { create(:ci_pipeline, project: public_project) }

    let(:params) { { pipeline_id: public_pipeline.id } }

    before do
      sign_in(create(:user))
    end

    it 'returns 404' do
      get project_gitlab_app_path(public_project, app_id, params)

      expect(response).to have_gitlab_http_status(:not_found)
    end
  end

  context 'when the user has no access to the project' do
    before do
      sign_in(create(:user))
    end

    it 'returns 404' do
      get_app

      expect(response).to have_gitlab_http_status(:not_found)
    end
  end

  context 'when the app does not exist' do
    let(:app_id) { 'unknown' }

    it 'returns 404' do
      get_app

      expect(response).to have_gitlab_http_status(:not_found)
    end
  end

  context 'when the gitlab_apps feature flag is disabled' do
    before do
      stub_feature_flags(gitlab_apps: false)
    end

    it 'returns 404' do
      get_app

      expect(response).to have_gitlab_http_status(:not_found)
    end
  end
end
