# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Projects::DeployKeysController, feature_category: :continuous_delivery do
  let_it_be(:project) { create(:project) }
  let(:user) { create(:user, maintainer_of: project) }

  before do
    sign_in(user)
  end

  describe 'POST /:namespace/:project/-/deploy_keys' do
    let(:deploy_key_attrs) { attributes_for(:deploy_key) }
    let(:title) { 'my-key' }
    let(:params) do
      {
        deploy_key: {
          title: title,
          key: deploy_key_attrs[:key],
          deploy_keys_projects_attributes: { '0' => { can_push: '1' } }
        }
      }
    end

    it 'records an audit event' do
      expect { post project_deploy_keys_path(project), params: params }
        .to change { AuditEventReader.count }.by(1)

      expect(response).to redirect_to(project_settings_repository_path(project, anchor: 'js-deploy-keys-settings'))
    end

    context 'when the account has configured ssh key expiry' do
      before do
        stub_licensed_features(ssh_key_expiration_policy: true)
        stub_application_setting(max_ssh_key_lifetime: 10)
      end

      it 'shows an alert with the validation error' do
        post project_deploy_keys_path(project), params: params

        expect(flash[:alert]).to eq(
          'Key has no expiration date but an expiration date is required for SSH keys on this instance. ' \
            'Contact the instance administrator.'
        )
      end
    end
  end

  describe 'PUT /:namespace/:project/-/deploy_keys/:id/enable' do
    let(:deploy_key) { create(:deploy_key) }
    let(:project2) { create(:project) }
    let!(:deploy_keys_project_internal) do
      create(:deploy_keys_project, project: project2, deploy_key: deploy_key)
    end

    context 'with user with permission' do
      before do
        project2.add_maintainer(user)
      end

      it 'records an audit event' do
        expect do
          put enable_project_deploy_key_path(project, deploy_key)
        end.to change { AuditEventReader.count }.by(1)
      end

      it 'returns 404' do
        put enable_project_deploy_key_path(project, 0)

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end
  end

  describe 'PUT /:namespace/:project/-/deploy_keys/:id/disable' do
    let(:deploy_key) { create(:deploy_key) }
    let!(:deploy_key_project) { create(:deploy_keys_project, project: project, deploy_key: deploy_key) }

    context 'with admin', :enable_admin_mode do
      before do
        sign_in(create(:admin))
      end

      it 'records an audit event' do
        expect do
          put disable_project_deploy_key_path(project, deploy_key)
        end.to change { AuditEventReader.count }.by(1)
      end
    end
  end
end
