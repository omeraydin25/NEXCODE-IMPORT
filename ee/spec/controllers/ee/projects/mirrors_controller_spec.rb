# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Projects::MirrorsController, feature_category: :source_code_management do
  include ReactiveCachingHelpers

  before do
    allow_next_instance_of(Import::ValidateRemoteGitEndpointService) do |service|
      allow(service).to receive(:execute).and_return(ServiceResponse.success)
    end
  end

  describe 'setting up a remote mirror' do
    let_it_be(:project) { create(:project) }
    let_it_be(:first_owner) { project.first_owner }

    let(:url) { 'http://foo.com' }

    context 'when the current project is a mirror' do
      let_it_be(:project) { create(:project, :mirror) }
      let_it_be(:first_owner) { project.first_owner }

      before do
        sign_in(first_owner)
      end

      it 'allows to create a remote mirror' do
        expect do
          do_put(project, remote_mirrors_attributes: { '0' => { 'enabled' => 1, 'url' => url } })
        end.to change { RemoteMirror.count }.to(1)
      end

      it 'allows to create a remote mirror with mirror_branch_regex' do
        expect do
          do_put(project, remote_mirrors_attributes: { '0' => { enabled: 1, url: url, mirror_branch_regex: 'test' } })
        end.to change { RemoteMirror.where(mirror_branch_regex: 'test').count }.to(1)
      end

      it 'allows only mirror protected branches' do
        expect do
          do_put(project, remote_mirrors_attributes: { '0' => { enabled: 1, url: url, only_protected_branches: true } })
        end.to change { RemoteMirror.where(only_protected_branches: true, mirror_branch_regex: nil).count }.to(1)
      end

      it 'allows mirror all branches' do
        expect do
          do_put(project, remote_mirrors_attributes: { '0' => { enabled: 1, url: url } })
        end.to change { RemoteMirror.where(only_protected_branches: false, mirror_branch_regex: nil).count }.to(1)
      end

      it 'do not allow invalid regex' do
        do_put(project, remote_mirrors_attributes: { '0' => { enabled: 1, url: url, mirror_branch_regex: '\\' } })
        expect(response).to redirect_to(project_settings_repository_path(project, anchor: 'js-push-remote-settings'))
        expect(flash[:alert]).to match(/Mirror branch regex not valid RE2 syntax: trailing/)
      end
    end

    context 'when the current project has a remote mirror' do
      let(:remote_mirror) { project.remote_mirrors.create!(enabled: 1, url: 'http://local.dev') }

      before do
        sign_in(first_owner)
      end

      context 'when mirror_user is unset' do
        it 'sets up a pull mirror with the mirror user set to the signed-in user' do
          expect(project.mirror_user).to be_nil

          do_put(project, mirror: true, import_url: 'http://local.dev')
          project.reload

          expect(project.mirror).to be(true)
          expect(project.unsafe_import_url).to eq('http://local.dev')
          expect(project.mirror_user).to eq(first_owner)
        end
      end

      context 'when mirror_user is not the current user' do
        it 'sets up a pull mirror with the mirror user set to the signed-in user' do
          new_user = create(:user)
          project.add_maintainer(new_user)

          do_put(project, mirror: true, mirror_user_id: new_user.id, import_url: 'http://local.dev')

          expect(project.mirror).to be(true)
          expect(project.unsafe_import_url).to eq('http://local.dev')
          expect(project.mirror_user).to eq(first_owner)
        end
      end
    end
  end

  describe 'setting up a mirror' do
    let(:url) { 'http://foo.com' }
    let(:project) { create(:project) }
    let(:first_owner) { project.first_owner }

    context 'when mirrors are disabled' do
      before do
        stub_application_setting(mirror_available: false)
      end

      context 'when user is admin', :enable_admin_mode do
        let(:admin) { create(:user, :admin) }

        it 'creates a new mirror' do
          sign_in(admin)

          expect do
            do_put(project, mirror: true, import_url: url)
          end.to change { Project.mirror.count }.to(1)
        end
      end

      context 'when user is not an admin' do
        it 'does not create a new mirror' do
          sign_in(first_owner)

          expect do
            do_put(project, mirror: true, import_url: url)
          end.not_to change { Project.mirror.count }
        end
      end
    end

    context 'when mirrors are enabled' do
      before do
        sign_in(first_owner)
      end

      context 'when project does not have a mirror' do
        it 'allows to create a mirror' do
          expect do
            do_put(project, mirror: true, mirror_user_id: first_owner.id, import_url: url)
          end.to change { Project.mirror.count }.to(1)
        end
      end

      context 'when project has a mirror' do
        let(:project) { create(:project, :mirror, :import_finished) }

        it 'is able to disable the mirror' do
          expect { do_put(project, mirror: false) }.to change { Project.mirror.count }.to(0)
        end
      end
    end

    context 'when the git import source is disabled #security' do
      before do
        stub_application_setting(import_sources: [])
        sign_in(first_owner)
      end

      where(attribute: %i[import_url username_only_import_url])

      with_them do
        it 'does not store the URL without a pull mirror' do
          do_put(project, mirror: false, attribute => url)

          expect(flash[:alert]).to eq('git import source is disabled')
          expect(project.reload.import_url).to be_nil
        end
      end
    end
  end

  describe 'forcing an update on a pull mirror' do
    it 'forces update' do
      project = create(:project, :mirror)
      sign_in(project.first_owner)

      Sidekiq::Testing.fake! do
        expect { put :update_now, params: { namespace_id: project.namespace.to_param, project_id: project.to_param } }
          .to change { UpdateAllMirrorsWorker.jobs.size }
          .by(1)
      end
    end

    context 'when sync_remote is given' do
      it 'updates the remote mirrors instead of pulling' do
        project = create(:project, :mirror, :remote_mirror)
        sign_in(project.first_owner)

        expect_next_found_instance_of(Project) do |found_project|
          expect(found_project).to receive(:update_remote_mirrors)
        end

        put :update_now, params: {
          namespace_id: project.namespace.to_param, project_id: project.to_param, sync_remote: true
        }

        expect(flash[:notice]).to eq('The remote repository is being updated...')
      end
    end
  end

  describe '#update' do
    let(:project) { create(:project, :mirror, :remote_mirror) }
    let(:first_owner) { project.first_owner }

    before do
      sign_in(first_owner)
    end

    around do |example|
      Sidekiq::Testing.fake! { example.run }
    end

    context 'for JSON' do
      it 'processes a successful update' do
        do_put(project, { mirror: true, import_url: 'https://updated.example.com' }, format: :json)

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response['import_url']).to eq('https://updated.example.com')
      end

      it 'processes an unsuccessful update' do
        do_put(project, { mirror: true, import_url: 'ftp://invalid.invalid' }, format: :json)

        expect(response).to have_gitlab_http_status(:unprocessable_entity)
        expect(json_response['unsafe_import_url'].first).to match(/is blocked/)
      end

      it "preserves the import_data object when the ID isn't in the request" do
        import_data_id = project.import_data.id

        do_put(project, { mirror: true, import_data_attributes: { password: 'update' } }, format: :json)

        expect(response).to have_gitlab_http_status(:ok)
        expect(project.reload_import_data.id).to eq(import_data_id)
      end

      it 'sets ssh_known_hosts_verified_at and verified_by when the update sets known hosts' do
        do_put(project, { mirror: true, import_data_attributes: { ssh_known_hosts: 'update' } }, format: :json)

        expect(response).to have_gitlab_http_status(:ok)

        import_data = project.reload_import_data
        expect(import_data.ssh_known_hosts_verified_at).to be_within(1.minute).of(Time.current)
        expect(import_data.ssh_known_hosts_verified_by).to eq(first_owner)
      end

      it 'unsets ssh_known_hosts_verified_at and verified_by when the update unsets known hosts' do
        project.import_data.update!(ssh_known_hosts: 'foo')

        do_put(project, { mirror: true, import_data_attributes: { ssh_known_hosts: '' } }, format: :json)

        expect(response).to have_gitlab_http_status(:ok)

        import_data = project.reload_import_data
        expect(import_data.ssh_known_hosts_verified_at).to be_nil
        expect(import_data.ssh_known_hosts_verified_by).to be_nil
      end

      it 'only allows the current user to be the mirror user' do
        other_user = create(:user)
        project.add_maintainer(other_user)

        do_put(project, { mirror: true, mirror_user_id: other_user.id }, format: :json)

        expect(project.reload.mirror_user).to eq(first_owner)
      end
    end

    context 'when URL validation is enabled' do
      before do
        stub_feature_flags(validate_pull_mirror_url: true)
      end

      context 'with a valid URL for a pull' do
        it 'processes a successful update' do
          do_put(project, mirror: true, username_only_import_url: "https://updated.example.com")

          expect(response).to redirect_to(project_settings_repository_path(project, anchor: 'js-push-remote-settings'))
          expect(flash[:notice]).to match(/successfully updated/)
        end
      end

      context 'with a invalid URL for a pull' do
        it 'processes an unsuccessful update' do
          do_put(project, mirror: true, username_only_import_url: "ftp://invalid.invalid'")

          expect(response).to redirect_to(project_settings_repository_path(project, anchor: 'js-push-remote-settings'))
          expect(flash[:alert]).to match(/is blocked/)
        end
      end

      context 'with an invalid port for a pull' do
        it 'processes an unsuccessful update' do
          do_put(project, mirror: true, username_only_import_url: 'https://updated.example.com:wrong_port')

          expect(response).to redirect_to(project_settings_repository_path(project, anchor: 'js-push-remote-settings'))
          expect(flash[:alert]).to match(/is blocked/)
        end
      end

      context 'when URL is valid but not accessible' do
        it 'returns an error' do
          allow_next_instance_of(Import::ValidateRemoteGitEndpointService) do |service|
            allow(service).to receive(:execute).and_return(
              ServiceResponse.error(message: 'Unable to access repository with the URL and credentials provided')
            )
          end

          do_put(project, mirror: true, username_only_import_url: 'https://updated.example.com')

          expect(response).to redirect_to(project_settings_repository_path(project, anchor: 'js-push-remote-settings'))
          expect(flash[:alert]).to match(/Unable to access repository/)
        end
      end
    end

    context 'when URL validation is disabled' do
      before do
        stub_feature_flags(validate_pull_mirror_url: false)
      end

      context 'with an invalid URL for a pull' do
        it 'allows the update without validation' do
          do_put(project, mirror: true, username_only_import_url: "http://not-existing-url-1/git")

          expect(response).to redirect_to(project_settings_repository_path(project, anchor: 'js-push-remote-settings'))
          expect(flash[:notice]).to match(/successfully updated/)
        end
      end
    end

    context 'when disabling an existing pull mirror' do
      let_it_be(:project) { create(:project, :mirror, import_url: 'https://example.com') }

      it 'does not validate URL when disabling mirror' do
        expect_next_instance_of(Projects::UpdateService) do |service|
          expect(service).to receive(:execute).and_call_original
        end

        do_put(project, mirror: false)

        expect(response).to redirect_to(project_settings_repository_path(project, anchor: 'js-push-remote-settings'))
        expect(flash[:notice]).to match(/successfully disabled/)
        expect(project.reload.mirror).to be_falsey
      end
    end

    context 'when setting up project mirror branches setting' do
      it 'mirror all branches' do
        do_put(project, mirror: true, only_mirror_protected_branches: false, mirror_branch_regex: nil)
        project.reload
        expect(project.only_mirror_protected_branches).to be_falsey
        expect(project.mirror_branch_regex).to be_nil
      end

      it 'enable mirror_branch_regex would ignore only_mirror_protected_branches' do
        do_put(project, mirror: true, only_mirror_protected_branches: true, mirror_branch_regex: 'text')
        project.reload
        expect(project.only_mirror_protected_branches).to be_falsey
        expect(project.mirror_branch_regex).to eq('text')
      end

      it 'enable mirror_branch_regex would disable only_protected_branches' do
        project.update!(only_mirror_protected_branches: true)
        do_put(project, mirror: true, mirror_branch_regex: 'text')
        project.reload
        expect(project.only_mirror_protected_branches).to be_falsey
        expect(project.mirror_branch_regex).to eq 'text'
      end

      it 'do not allow invalid regex' do
        do_put(project, mirror: true, mirror_branch_regex: '\\')
        expect(response).to redirect_to(project_settings_repository_path(project, anchor: 'js-push-remote-settings'))
        expect(flash[:alert]).to match(/Project setting mirror branch regex not valid RE2 syntax: trailing/)
      end
    end
  end

  def do_put(project, options, extra_attrs = {})
    attrs = extra_attrs.merge(namespace_id: project.namespace.to_param, project_id: project.to_param)
    attrs[:project] = options

    put :update, params: attrs
  end
end
