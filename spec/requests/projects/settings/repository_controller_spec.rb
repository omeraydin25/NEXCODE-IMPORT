# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Projects::Settings::RepositoryController, feature_category: :source_code_management do
  let_it_be_with_reload(:project) { create(:project, :repository) }
  let_it_be(:user) { create(:user, maintainer_of: project) }

  before do
    sign_in(user)
  end

  describe 'GET #show' do
    before do
      allow(Project).to receive(:find_by_full_path).and_return(project)
    end

    it 'renders the show template successfully' do
      get project_settings_repository_path(project)

      expect(response).to have_gitlab_http_status(:ok)
      expect(response).to render_template(:show)
    end

    it 'shows an unchecked negated closing keywords setting when the feature flag is enabled' do
      get project_settings_repository_path(project)

      checkbox = negated_closing_keywords_checkbox

      expect(checkbox).to be_present
      expect(checkbox[:checked]).to be_nil
      expect(response.body).to include(s_('ProjectSettings|Ignore negated closing keywords'))
    end

    it 'checks the negated closing keywords setting when the project has it on' do
      project.project_setting.update!(ignore_negated_closing_keywords: true)

      get project_settings_repository_path(project)

      expect(negated_closing_keywords_checkbox[:checked]).to eq('checked')
    end

    it 'hides the negated closing keywords setting when the feature flag is disabled' do
      stub_feature_flags(ignore_negated_issue_closing_keywords: false)
      project.project_setting.update!(ignore_negated_closing_keywords: true)

      get project_settings_repository_path(project)

      expect(negated_closing_keywords_checkbox).to be_nil
      expect(response.body).not_to include(s_('ProjectSettings|Ignore negated closing keywords'))
    end

    it 'returns 404 for a non-HTML format' do
      get project_settings_repository_path(project, format: :json)

      expect(response).to have_gitlab_http_status(:not_found)
    end

    it 'memoizes tag_names call' do
      expect(project.repository).to receive(:tag_names).once.and_call_original

      get project_settings_repository_path(project)
    end

    it 'memoizes branch_names call' do
      expect(project.repository).to receive(:branch_names).once.and_call_original

      get project_settings_repository_path(project)
    end

    def negated_closing_keywords_checkbox
      Nokogiri::HTML.parse(response.body).at_css(
        'input[type="checkbox"][name="project[project_setting_attributes][ignore_negated_closing_keywords]"]'
      )
    end
  end
end
