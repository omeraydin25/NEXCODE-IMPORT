# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Projects::ImportsController, feature_category: :importers do
  let(:user) { create(:user) }
  let(:project) { create(:project) }

  before do
    sign_in(user)
  end

  context 'for GET #show' do
    before do
      stub_licensed_features(custom_project_templates: true)

      project.import_state.update!(status: :started)
    end

    context 'when import type is gitlab_custom_project_template' do
      let(:project) do
        create(:project_empty_repo,
          import_type: 'gitlab_custom_project_template',
          import_url: 'https://github.com/vim/vim.git',
          namespace: group
        )
      end

      context 'when developer is allowed to create projects' do
        let(:group) { create(:group, project_creation_level: Gitlab::Access::DEVELOPER_PROJECT_ACCESS) }

        before do
          group.add_developer(user)
        end

        it 'returns 200 response' do
          get :show, params: { namespace_id: project.namespace.to_param, project_id: project }

          expect(response).to have_gitlab_http_status(:success)
        end
      end

      context 'when developer is not allowed to create projects' do
        let(:group) { create(:group, project_creation_level: Gitlab::Access::MAINTAINER_PROJECT_ACCESS) }

        before do
          group.add_developer(user)
        end

        it 'returns 404 response' do
          get :show, params: { namespace_id: project.namespace.to_param, project_id: project }
          expect(response).to have_gitlab_http_status(:not_found)
        end
      end
    end
  end

  context 'for POST #create' do
    before do
      project.add_maintainer(user)
    end

    context 'when mirror user is not the current user' do
      it 'only assigns the current user' do
        allow_next_instance_of(EE::Project) do |instance|
          allow(instance).to receive(:add_import_job)
        end

        new_user = create(:user)
        project.add_maintainer(new_user)

        post :create, params: {
          namespace_id: project.namespace.to_param,
          project_id: project,
          project: { mirror: true, mirror_user_id: new_user.id, import_url: 'http://local.dev' }
        }, format: :json

        expect(project.reload.mirror).to be(true)
        expect(project.reload.mirror_user.id).to eq(user.id)
      end
    end

    context 'when the git import source is disabled and pull mirroring is unavailable #security' do
      before do
        stub_application_setting(import_sources: ['gitlab_project'], mirror_available: false)
      end

      it 'returns 404 and does not save the mirror' do
        post :create, params: {
          namespace_id: project.namespace.to_param,
          project_id: project,
          project: { mirror: true, import_url: 'http://local.dev' }
        }

        expect(response).to have_gitlab_http_status(:not_found)
        expect(project.reload).to have_attributes(mirror: false, import_url: nil)
      end
    end

    context 'when the project is a pull mirror and the git import source is disabled #security' do
      let(:project) { create(:project, :mirror) }

      before do
        stub_application_setting(import_sources: ['gitlab_project'])
      end

      it 'returns 404 and saves nothing when the request disables the mirror' do
        original_import_url = project.import_url

        post :create, params: {
          namespace_id: project.namespace.to_param,
          project_id: project,
          project: { mirror: false, import_url: 'http://local.dev' }
        }

        expect(response).to have_gitlab_http_status(:not_found)
        expect(project.reload).to have_attributes(mirror: true, import_url: original_import_url)
      end

      it 'schedules the import when the request does not change the mirror' do
        allow(RepositoryImportWorker).to receive(:perform_async)

        post :create, params: {
          namespace_id: project.namespace.to_param,
          project_id: project,
          project: { import_url: 'http://local.dev' }
        }

        expect(response).to redirect_to(project_import_path(project))
        expect(RepositoryImportWorker).to have_received(:perform_async)
      end
    end
  end
end
