# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Projects::Import::JiraController, feature_category: :team_planning do
  include JiraIntegrationHelpers

  let_it_be(:user) { create(:user) }
  let_it_be(:project) { create(:project) }

  shared_examples 'redirect with error' do |error|
    it 'redirects to project issues path' do
      subject

      expect(response).to redirect_to(project_issues_path(project))
    end

    it 'renders a correct error' do
      subject

      expect(flash[:notice]).to eq(error)
    end
  end

  shared_examples 'template with no message' do
    it 'does not set any message' do
      subject

      expect(flash).to be_empty
    end

    it 'renders show template' do
      subject

      expect(response).to have_gitlab_http_status(:ok)
      expect(response.body).to include('js-jira-import-root')
    end
  end

  shared_examples 'users without permissions' do
    context 'with anonymous user' do
      it 'redirects to new user page' do
        subject

        expect(response).to redirect_to(new_user_session_path)
      end
    end

    context 'when logged user is a developer' do
      before_all do
        project.add_developer(user)
      end

      before do
        create(:jira_integration, project: project)
        stub_jira_integration_test

        sign_in(user)
      end

      it_behaves_like 'redirect with error', 'You do not have permissions to run the import.'
    end
  end

  describe 'GET /:namespace/:project/-/import/jira' do
    subject { get project_import_jira_path(project) }

    it_behaves_like 'users without permissions'

    context 'with Jira integration configuration' do
      let_it_be(:maintainer) { create(:user, maintainer_of: project) }

      before do
        sign_in(maintainer)
      end

      context 'when Jira service is not enabled for the project' do
        it_behaves_like 'template with no message'
      end

      context 'when Jira service is not configured correctly for the project' do
        let_it_be(:jira_integration) { create(:jira_integration, project: project) }

        before do
          WebMock.stub_request(:get, 'https://jira.example.com/rest/api/2/serverInfo')
            .to_raise(JIRA::HTTPError.new(instance_double(Net::HTTPResponse, message: 'Some failure.', code: '500')))
        end

        it_behaves_like 'template with no message'
      end
    end
  end
end
