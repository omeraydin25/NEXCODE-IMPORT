# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Projects::MattermostsController, feature_category: :integrations do
  let_it_be(:project) { create(:project) }
  let_it_be(:user) { create(:user) }

  before_all do
    project.add_maintainer(user)
  end

  before do
    sign_in(user)
  end

  describe 'GET /:namespace/:project/-/mattermost/new' do
    before do
      allow_next_instance_of(Integrations::MattermostSlashCommands) do |instance|
        allow(instance).to receive(:list_teams).and_return([[], nil])
      end
    end

    it 'accepts the request' do
      get new_project_mattermost_path(project)

      expect(response).to have_gitlab_http_status(:ok)
    end

    it_behaves_like 'hides the settings search bar' do
      subject(:new_request) { get new_project_mattermost_path(project) }
    end
  end

  describe 'POST /:namespace/:project/-/mattermost' do
    let(:mattermost_params) { { trigger: 'http://localhost:3000/trigger', team_id: 'abc' } }

    subject(:create_request) do
      post project_mattermost_path(project), params: { mattermost: mattermost_params }
    end

    context 'when integration is nil' do
      before do
        # rubocop:disable RSpec/AnyInstanceOf -- next_instance does not work in this scenario
        allow_any_instance_of(Project).to receive(:find_or_initialize_integration).and_return(nil)
        # rubocop:enable RSpec/AnyInstanceOf
      end

      it 'renders 404' do
        create_request

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end

    context 'when no request can be made to mattermost' do
      it 'redirects to the new page' do
        allow_next_instance_of(Integrations::MattermostSlashCommands) do |instance|
          allow(instance).to receive(:configure).and_return([false, "error message"])
        end

        create_request

        expect(response).to redirect_to(new_project_mattermost_url(project))
      end
    end

    context 'when the request is successful' do
      before do
        allow_next_instance_of(::Mattermost::Command) do |instance|
          allow(instance).to receive(:create).and_return('token')
        end
      end

      it 'redirects to the integration edit page' do
        create_request

        integration = project.integrations.last

        expect(response).to redirect_to(edit_project_settings_integration_path(project, integration))
      end
    end
  end
end
