# frozen_string_literal: true

RSpec.shared_examples 'commits API param validations' do
  shared_examples 'returns bad request - validation error' do |expected_message|
    it 'returns error' do
      workhorse_body_upload(url, params)

      expect(response).to have_gitlab_http_status(:bad_request)
      expect(json_response['message']).to eq("400 Bad request - #{expected_message}")
    end
  end

  context 'without workhorse headers', :verify_workhorse_jwt do
    let(:workhorse_headers) { {} }

    it 'returns forbidden' do
      workhorse_body_upload(url, params)

      expect(response).to have_gitlab_http_status(:forbidden)
    end
  end

  context 'when unauthenticated', 'and project is public' do
    let_it_be(:project) { create(:project, :public, :repository) }
    let!(:url) { api("/projects/#{project_id}/repository/commits", nil) }

    it_behaves_like '401 response' do
      let(:request) { workhorse_body_upload(url, params) }
    end
  end

  context 'with a user without permissions' do
    let!(:url) { api("/projects/#{project_id}/repository/commits", guest) }

    it 'returns a 403 unauthorized' do
      workhorse_body_upload(url, params)

      expect(response).to have_gitlab_http_status(:forbidden)
    end
  end

  it 'returns a 400 bad request if no params are given' do
    workhorse_body_upload(url, {})

    expect(response).to have_gitlab_http_status(:bad_request)
  end

  context 'missing branch' do
    let(:params) { super().except(:branch) }

    it_behaves_like 'returns bad request - validation error', "branch is required"
  end

  context 'blank branch' do
    let(:params) { super().merge(branch: '') }

    it_behaves_like 'returns bad request - validation error', "branch is required"
  end

  context 'missing commit_message' do
    let(:params) { super().except(:commit_message) }

    it_behaves_like 'returns bad request - validation error', "commit_message is required"
  end

  context 'missing actions' do
    let(:params) { super().except(:actions) }

    it_behaves_like 'returns bad request - validation error', "Provide at least one action, or set allow_empty to true"
  end

  context 'when actions is not an array' do
    let(:params) { super().merge(actions: 'not an array') }

    it_behaves_like 'returns bad request - validation error', "actions must be an array"
  end

  context 'actions validation' do
    context 'missing action' do
      let(:params) { super().merge(actions: [{ file_path: '/test.rb', content: 'puts 8' }]) }

      it_behaves_like 'returns bad request - validation error', "actions[0][action] is required"
    end

    context 'missing file_path' do
      let(:params) { super().merge(actions: [{ action: 'create', content: 'puts 8' }]) }

      it_behaves_like 'returns bad request - validation error', "actions[0][file_path] is required"
    end

    context 'invalid action' do
      let(:params) { super().merge(actions: [{ action: 'invalid', file_path: '/test.rb', content: 'puts 8' }]) }

      it_behaves_like 'returns bad request - validation error', "actions[0][action] must be one of: create, update, move, delete, chmod"
    end

    context 'update action missing content' do
      let(:params) { super().merge(actions: [{ action: 'update', file_path: '/test.rb' }]) }

      it_behaves_like 'returns bad request - validation error', "actions[0][content] is required for update action"
    end

    context 'move action missing previous_path' do
      let(:params) { super().merge(actions: [{ action: 'move', file_path: '/new_test.rb', content: 'puts 8' }]) }

      it_behaves_like 'returns bad request - validation error', "actions[0][previous_path] is required for move action"
    end

    context 'invalid encoding' do
      let(:params) do
        super().merge(actions: [{ action: 'create', file_path: '/test.rb', content: 'puts 8', encoding: 'invalid' }])
      end

      it_behaves_like 'returns bad request - validation error', "actions[0][encoding] must be text or base64"
    end

    context 'chmod action missing execute_filemode' do
      let(:params) { super().merge(actions: [{ action: 'chmod', file_path: '/test.rb' }]) }

      it_behaves_like 'returns bad request - validation error', "actions[0][execute_filemode] is required for chmod action"
    end

    context 'chmod action with invalid execute_filemode' do
      let(:params) do
        super().merge(actions: [{ action: 'chmod', file_path: '/test.rb', execute_filemode: 'invalid' }])
      end

      it_behaves_like 'returns bad request - validation error', "actions[0][execute_filemode] must be a boolean"
    end
  end

  context 'with non-string parameter types' do
    using RSpec::Parameterized::TableSyntax

    context 'for top-level parameters' do
      where(:param_name, :param_value) do
        :branch         | { nested: 'object' }
        :commit_message | { nested: 'object' }
        :start_branch   | { nested: 'object' }
        :start_sha      | { nested: 'object' }
        :author_email   | { nested: 'object' }
        :author_name    | { nested: 'object' }
        :branch         | ['array']
        :commit_message | ['array']
        :start_branch   | ['array']
        :start_sha      | ['array']
        :author_email   | ['array']
        :author_name    | ['array']
      end

      with_them do
        let(:params) { super().merge(param_name => param_value) }

        it 'returns bad request with type validation error' do
          workhorse_body_upload(url, params)

          expect(response).to have_gitlab_http_status(:bad_request)
          expect(json_response['message']).to eq("400 Bad request - #{param_name} must be a string")
        end
      end
    end

    context 'for action parameters' do
      where(:param_name, :param_value) do
        :file_path      | { nested: 'object' }
        :previous_path  | { nested: 'object' }
        :last_commit_id | { nested: 'object' }
        :file_path      | ['array']
        :previous_path  | ['array']
        :last_commit_id | ['array']
      end

      with_them do
        let(:params) do
          super().merge(actions: [{ action: 'create', file_path: '/test.rb', content: 'puts 8', param_name => param_value }])
        end

        it 'returns bad request with type validation error' do
          workhorse_body_upload(url, params)

          expect(response).to have_gitlab_http_status(:bad_request)
          expect(json_response['message']).to eq("400 Bad request - actions[0][#{param_name}] must be a string")
        end
      end
    end
  end
end

RSpec.shared_examples 'commits API create actions' do
  let(:new_file_path) { file_path_sequencer.next }
  let(:message) { 'Created a new file with a very very looooooooooooooooooooooooooooooooooooooooooooooong commit message' }
  let(:create_content) { 'puts 8' }

  let(:invalid_c_params) do
    {
      branch: 'master',
      commit_message: message,
      actions: [
        {
          action: 'create',
          file_path: 'files/ruby/popen.rb',
          content: 'puts 8'
        }
      ]
    }
  end

  let(:valid_c_params) do
    {
      branch: 'master',
      commit_message: message,
      actions: [
        {
          action: 'create',
          file_path: new_file_path,
          content: create_content
        }
      ]
    }
  end

  let(:valid_utf8_c_params) do
    {
      branch: 'master',
      commit_message: message,
      actions: [
        {
          action: 'create',
          file_path: new_file_path,
          content: 'puts 🦊'
        }
      ]
    }
  end

  shared_examples_for 'successfully creates the commit' do
    before do
      workhorse_body_upload(url, params)
    end

    it 'creates the commit' do
      expect(response).to have_gitlab_http_status(:created)
      expect(json_response['title']).to eq(message)
      expect(json_response['committer_name']).to eq(user.name)
      expect(json_response['committer_email']).to eq(user.email)
    end
  end

  context 'when using oauth access token authentication' do
    let!(:url) { api("/projects/#{project_id}/repository/commits", user, oauth_access_token: oauth_token) }

    subject(:request) { workhorse_body_upload(url, valid_c_params) }

    context 'when using Web IDE OAuth token', :snowplow, :clean_gitlab_redis_sessions do
      let(:web_ide_oauth_app) { create(:oauth_application, name: 'GitLab Web IDE', trusted: true, confidential: false, scopes: "api") }
      let(:oauth_token) { create(:oauth_access_token, user: user, application: web_ide_oauth_app) }

      before do
        allow(ApplicationSetting).to receive(:current).and_return(ApplicationSetting.new)
        stub_application_setting(web_ide_oauth_application: web_ide_oauth_app)
      end

      it_behaves_like 'internal event tracking' do
        let(:event) { 'create_commit_from_web_ide' }
        let(:namespace) { project.namespace.reload }
      end

      it_behaves_like 'internal event tracking' do
        let(:event) { 'g_edit_by_web_ide' }
        let(:namespace) { project.namespace.reload }
      end

      describe 'CI config file creation tracking' do
        let_it_be_with_reload(:project) { create(:project, :repository) }
        let!(:url) { api("/projects/#{project.id}/repository/commits", user, oauth_access_token: oauth_token) }
        let(:event) { 'create_ci_config_file_from_web_ide' }

        before do
          project.add_maintainer(user)
        end

        context 'when creating CI config file on default branch' do
          let(:valid_c_params) do
            {
              branch: project.default_branch,
              commit_message: message,
              actions: [{ action: 'create', file_path: project.ci_config_path_or_default, content: 'image: ruby:3.0' }]
            }
          end

          it 'tracks create_ci_config_file_from_web_ide event' do
            expect { request }
              .to trigger_internal_events(event)
              .with(user: user, project: project, namespace: project.namespace, category: 'InternalEventTracking')
          end
        end

        context 'when creating CI config file on feature branch' do
          let_it_be(:feature_branch_project) { create(:project, :repository) }
          let!(:url) { api("/projects/#{feature_branch_project.id}/repository/commits", user, oauth_access_token: oauth_token) }

          let(:valid_c_params) do
            {
              branch: 'feature-branch',
              start_branch: feature_branch_project.default_branch,
              commit_message: message,
              actions: [{ action: 'create', file_path: feature_branch_project.ci_config_path_or_default, content: 'image: ruby:3.0' }]
            }
          end

          before do
            feature_branch_project.add_maintainer(user)
          end

          it 'tracks create_ci_config_file_from_web_ide event' do
            expect { request }
              .to trigger_internal_events(event)
              .with(user: user, project: feature_branch_project, namespace: feature_branch_project.namespace, category: 'InternalEventTracking')
          end
        end

        context 'when updating CI config file' do
          let(:valid_c_params) do
            {
              branch: project.default_branch,
              commit_message: message,
              actions: [{ action: 'update', file_path: project.ci_config_path_or_default, content: 'image: ruby:3.1' }]
            }
          end

          before do
            Files::CreateService.new(
              project, user,
              start_branch: project.default_branch,
              branch_name: project.default_branch,
              commit_message: 'Add CI config',
              file_path: project.ci_config_path_or_default,
              file_content: 'image: ruby:3.0'
            ).execute
          end

          it_behaves_like 'internal event not tracked'
        end

        context 'when creating non-CI config file' do
          let(:valid_c_params) do
            {
              branch: project.default_branch,
              commit_message: message,
              actions: [{ action: 'create', file_path: 'README.md', content: '# Hello' }]
            }
          end

          it_behaves_like 'internal event not tracked'
        end

        context 'when project has custom CI config path' do
          let_it_be(:custom_project) { create(:project, :repository, ci_config_path: 'custom/ci.yml') }
          let!(:url) { api("/projects/#{custom_project.id}/repository/commits", user, oauth_access_token: oauth_token) }

          let(:valid_c_params) do
            {
              branch: custom_project.default_branch,
              commit_message: message,
              actions: [{ action: 'create', file_path: 'custom/ci.yml', content: 'image: ruby:3.0' }]
            }
          end

          before do
            custom_project.add_maintainer(user)
          end

          it 'tracks create_ci_config_file_from_web_ide event' do
            expect { request }
              .to trigger_internal_events(event)
              .with(user: user, project: custom_project, namespace: custom_project.namespace, category: 'InternalEventTracking')
          end
        end

        context 'when commit fails' do
          let(:valid_c_params) do
            {
              branch: project.default_branch,
              commit_message: message,
              actions: [{ action: 'create', file_path: project.ci_config_path_or_default, content: 'image: ruby:3.0' }]
            }
          end

          before do
            allow_next_instance_of(Files::MultiService) do |service|
              allow(service).to receive(:execute).and_return({ status: :error, message: 'Commit failed' })
            end
          end

          it_behaves_like 'internal event not tracked'
        end
      end
    end

    context 'when using non-Web IDE OAuth token' do
      let(:other_oauth_app) { create(:oauth_application, name: "Other App", scopes: "api") }
      let(:oauth_token) { create(:oauth_access_token, user: user, application: other_oauth_app) }
      let(:web_ide_oauth_app) { create(:oauth_application, name: 'GitLab Web IDE', trusted: true, confidential: false, scopes: "api") }

      before do
        allow(ApplicationSetting).to receive(:current).and_return(ApplicationSetting.new)
        stub_application_setting(web_ide_oauth_application: web_ide_oauth_app)
      end

      it 'does not increment the usage counters' do
        expect(::Gitlab::InternalEvents).not_to receive(:track_event)

        request
      end
    end

    context 'when Web IDE OAuth application is not configured' do
      let(:oauth_token) { create(:oauth_access_token, user: user) }

      before do
        stub_application_setting({ web_ide_oauth_application: nil })
      end

      it 'does not increment the usage counters' do
        expect(::Gitlab::InternalEvents).not_to receive(:track_event)

        request
      end
    end
  end

  context 'when using OAuth token with nil application' do
    let(:oauth_token) { create(:oauth_access_token, user: user, application: nil, scopes: 'api') }

    it 'successfully creates the commit without raising NoMethodError' do
      workhorse_body_upload(url, valid_c_params)

      expect(response).to have_gitlab_http_status(:created)
      expect(json_response['title']).to eq(message)
    end
  end

  context 'when using personal access token', :snowplow, :clean_gitlab_redis_sessions do
    let(:personal_access_token) { create(:personal_access_token, scopes: ['api'], user: user) }
    let(:web_ide_oauth_app) { create(:oauth_application, name: 'GitLab Web IDE', trusted: true, confidential: false, scopes: "api") }

    let!(:url) { api("/projects/#{project_id}/repository/commits", user, personal_access_token: personal_access_token) }

    before do
      allow(ApplicationSetting).to receive(:current).and_return(ApplicationSetting.new)
      stub_application_setting(web_ide_oauth_application: web_ide_oauth_app)

      workhorse_body_upload(url, valid_c_params)
    end

    it 'does not increment the usage counters' do
      expect(::Gitlab::InternalEvents).not_to receive(:track_event)
    end

    it 'sends successful response code' do
      expect(response).to have_gitlab_http_status(:created)
    end
  end

  context 'when using warden', :snowplow, :clean_gitlab_redis_sessions do
    before do
      stub_session(session_data: { 'warden.user.user.key' => [[user.id], user.authenticatable_salt] })
      workhorse_body_upload(url, valid_c_params)
    end

    it 'does not increment the usage counters' do
      expect(::Gitlab::InternalEvents).not_to receive(:track_event)
    end
  end

  context 'when actions does not touch files' do
    let(:base_params) do
      {
        branch: 'master',
        commit_message: 'message'
      }
    end

    shared_examples 'warns the user' do
      it 'returns a 400 with the proper message' do
        expect(response).to have_gitlab_http_status(:bad_request)

        msg = "400 Bad request - Provide at least one action, or set allow_empty to true"
        expect(json_response['message']).to eq(msg)
      end
    end

    shared_examples 'creates an empty commit' do
      it 'returns 200 and creates the empty commit' do
        expect(response).to have_gitlab_http_status(:created)
        expect(json_response['title']).to eq('message')
        expect(json_response['stats']['additions']).to eq(0)
        expect(json_response['stats']['deletions']).to eq(0)
        expect(json_response['stats']['total']).to eq(0)
      end
    end

    context 'when actions is empty' do
      let(:params) { base_params.merge(actions: [], allow_empty: allow_empty) }

      context 'when allow_empty is true' do
        let(:allow_empty) { true }

        before do
          workhorse_body_upload(url, params)
        end

        include_examples 'creates an empty commit'
      end

      context 'when allow_empty is false' do
        let(:allow_empty) { false }

        before do
          workhorse_body_upload(url, params)
        end

        include_examples 'warns the user'
      end

      context 'when allow_empty is nil' do
        let(:allow_empty) { nil }

        before do
          workhorse_body_upload(url, params)
        end

        include_examples 'warns the user'
      end

      context 'when allow_empty is not passed' do
        let(:params) { base_params.merge(actions: []) }

        before do
          workhorse_body_upload(url, params)
        end

        include_examples 'warns the user'
      end
    end

    context 'when actions is not passed' do
      let(:params) { base_params.merge(allow_empty: allow_empty) }

      context 'when allow_empty is true' do
        let(:allow_empty) { true }

        before do
          workhorse_body_upload(url, params)
        end

        include_examples 'creates an empty commit'
      end

      context 'when allow_empty is false' do
        let(:allow_empty) { false }

        before do
          workhorse_body_upload(url, params)
        end

        include_examples 'warns the user'
      end

      context 'when allow_empty is nil' do
        let(:allow_empty) { nil }

        before do
          workhorse_body_upload(url, params)
        end

        include_examples 'warns the user'
      end

      context 'when allow_empty is not passed' do
        let(:params) { base_params }

        before do
          workhorse_body_upload(url, params)
        end

        include_examples 'warns the user'
      end
    end
  end

  context 'a new file in project repo' do
    context 'when user is a direct project member' do
      let(:params) { valid_c_params }

      it_behaves_like 'successfully creates the commit'
    end

    context 'when user is an inherited guest from the group' do
      let!(:url) { api("/projects/#{project.id}/repository/commits", inherited_guest) }

      context 'when project is public with private repository' do
        let(:project) { create(:project, :public, :repository, :repository_private, group: group) }

        it_behaves_like '403 response' do
          let(:request) { workhorse_body_upload(url, valid_c_params) }
          let(:message) { '403 Forbidden' }
        end
      end

      context 'when project is private' do
        let(:project) { create(:project, :private, :repository, group: group) }

        it_behaves_like '403 response' do
          let(:request) { workhorse_body_upload(url, valid_c_params) }
          let(:message) { '403 Forbidden' }
        end
      end
    end

    context 'when creating a commit with file actions' do
      let(:base_params) do
        {
          branch: 'master',
          commit_message: message,
          actions: [
            {
              action: 'create',
              file_path: new_file_path,
              content: 'puts 8'
            }
          ]
        }
      end

      shared_examples 'creates a commit' do
        it 'creates the commit' do
          expect(response).to have_gitlab_http_status(:created)
          expect(json_response['title']).to eq(message)
          expect(json_response['stats']['additions']).to eq(1)
          expect(json_response['stats']['deletions']).to eq(0)
          expect(json_response['stats']['total']).to eq(1)
        end
      end

      context 'when allow_empty is true' do
        let(:params) { base_params.merge(allow_empty: true) }

        before do
          workhorse_body_upload(url, params)
        end

        include_examples 'creates a commit'
      end

      context 'when allow_empty is false' do
        let(:params) { base_params.merge(allow_empty: false) }

        before do
          workhorse_body_upload(url, params)
        end

        include_examples 'creates a commit'
      end

      context 'when allow_empty is nil' do
        let(:params) { base_params.merge(allow_empty: nil) }

        before do
          workhorse_body_upload(url, params)
        end

        include_examples 'creates a commit'
      end

      context 'when allow_empty is missing' do
        let(:params) { base_params }

        before do
          workhorse_body_upload(url, params)
        end

        include_examples 'creates a commit'
      end
    end
  end

  context 'when repository is empty' do
    let!(:project) { create(:project, :empty_repo) }

    context 'when params are valid' do
      let(:params) { valid_c_params }

      it_behaves_like 'successfully creates the commit'
    end

    context 'when branch name is invalid' do
      before do
        workhorse_body_upload(url, valid_c_params.merge(branch: 'wrong:name'))
      end

      it { expect(response).to have_gitlab_http_status(:bad_request) }
    end
  end

  context 'a new file with utf8 chars in project repo' do
    let(:params) { valid_utf8_c_params }

    it_behaves_like 'successfully creates the commit'
  end

  it 'returns a 400 bad request if file exists' do
    workhorse_body_upload(url, invalid_c_params)

    expect(response).to have_gitlab_http_status(:bad_request)
  end

  context 'with project path containing a dot in URL' do
    let(:url) { api("/projects/#{CGI.escape(project.full_path)}/repository/commits", user) }

    it 'a new file in project repo' do
      workhorse_body_upload(url, valid_c_params)

      expect(response).to have_gitlab_http_status(:created)
    end
  end

  context 'when committing to a new branch' do
    def last_commit_id(project, branch_name)
      project.repository.find_branch(branch_name)&.dereferenced_target&.id
    end

    before do
      valid_c_params[:start_branch] = 'master'
      valid_c_params[:branch] = new_branch_name
    end

    context 'when the API user is a guest' do
      let(:public_project) { create(:project, :public, :repository) }
      let(:url) { api("/projects/#{public_project.id}/repository/commits", guest) }
      let(:guest) { create(:user, guest_of: public_project) }

      it 'returns a 403' do
        workhorse_body_upload(url, valid_c_params)

        expect(response).to have_gitlab_http_status(:forbidden)
      end

      context 'when start_project is provided' do
        context 'when posting to a forked project the user owns' do
          let(:forked_project) { fork_project(public_project, guest, namespace: guest.namespace, repository: true) }
          let(:url) { api("/projects/#{forked_project.id}/repository/commits", guest) }

          context 'identified by Integer (id)' do
            before do
              valid_c_params[:start_project] = public_project.id
            end

            it 'adds a new commit to forked_project and returns a 201', :sidekiq_might_not_need_inline do
              expect_request_with_status(201) { workhorse_body_upload(url, valid_c_params) }
                .to change { last_commit_id(forked_project, valid_c_params[:branch]) }
                .and not_change { last_commit_id(public_project, valid_c_params[:start_branch]) }
            end
          end

          context 'identified by String (full_path)' do
            before do
              valid_c_params[:start_project] = public_project.full_path
            end

            it 'adds a new commit to forked_project and returns a 201', :sidekiq_might_not_need_inline do
              expect_request_with_status(201) { workhorse_body_upload(url, valid_c_params) }
                .to change { last_commit_id(forked_project, valid_c_params[:branch]) }
                .and not_change { last_commit_id(public_project, valid_c_params[:start_branch]) }
            end
          end

          context 'when branch already exists', :sidekiq_might_not_need_inline do
            before do
              valid_c_params.delete(:start_branch)
              valid_c_params[:branch] = 'master'
              valid_c_params[:start_project] = public_project.id
            end

            it 'returns a 400' do
              workhorse_body_upload(url, valid_c_params)

              expect(response).to have_gitlab_http_status(:bad_request)
              expect(json_response['message']).to eq("A branch called 'master' already exists. Switch to that branch in order to make changes")
            end

            context 'when force is set to true' do
              before do
                valid_c_params[:force] = true
              end

              it 'adds a new commit to forked_project and returns a 201' do
                expect_request_with_status(201) { workhorse_body_upload(url, valid_c_params) }
                  .to change { last_commit_id(forked_project, valid_c_params[:branch]) }
                  .and not_change { last_commit_id(public_project, valid_c_params[:branch]) }
              end
            end
          end

          context 'when start_sha is also provided' do
            let(:forked_project) { fork_project(public_project, guest, namespace: guest.namespace, repository: false) }
            let(:start_sha) { public_project.repository.commit.parent.sha }

            before do
              # initialize an empty repository to force fetching from the original project
              forked_project.repository.create_if_not_exists

              valid_c_params[:start_project] = public_project.id
              valid_c_params[:start_sha] = start_sha
              valid_c_params.delete(:start_branch)
            end

            it 'fetches the start_sha from the original project to use as parent commit and returns a 201' do
              expect_request_with_status(201) { workhorse_body_upload(url, valid_c_params) }
                .to change { last_commit_id(forked_project, valid_c_params[:branch]) }
                .and not_change { last_commit_id(forked_project, 'master') }

              last_commit = forked_project.repository.find_branch(valid_c_params[:branch]).dereferenced_target
              expect(last_commit.parent_id).to eq(start_sha)
            end
          end
        end

        context 'when project repository access becomes restricted after being forked' do
          let!(:fork_owner) { create(:user) }
          let!(:forked_project) { fork_project(public_project, fork_owner, namespace: fork_owner.namespace, repository: true) }
          let(:url) { api("/projects/#{forked_project.id}/repository/commits", fork_owner) }

          before do
            # Restrict repository visibility of the public project
            public_project.merge_requests_access_level = 'private'
            public_project.builds_access_level = 'private'
            public_project.repository_access_level = 'private'
            public_project.save!

            valid_c_params[:start_branch] = 'master'
            valid_c_params[:branch] = new_branch_name
            valid_c_params[:start_project] = public_project.id
          end

          after do
            # Reopen repository visibility of the public project
            public_project.merge_requests_access_level = 'enabled'
            public_project.repository_access_level = 'enabled'
            public_project.builds_access_level = 'enabled'
            public_project.save!
          end

          it 'returns a 403' do
            workhorse_body_upload(url, valid_c_params)

            expect(response).to have_gitlab_http_status(:forbidden)
            expect(json_response['message'])
              .to eq("Project is not included in the fork network for #{public_project.full_name}")
          end
        end

        context 'when fork owner has no more access to a private repository' do
          let_it_be(:private_project) { create(:project, :private, :repository) }
          let_it_be(:fork_owner) { create(:user) }
          let_it_be(:fork_owner_membership) { private_project.add_developer(fork_owner) }
          let_it_be(:forked_project) { fork_project(private_project, fork_owner, namespace: fork_owner.namespace, repository: true) }
          let(:url) { api("/projects/#{forked_project.id}/repository/commits", fork_owner) }

          before do
            # Restrict user from repository
            Members::DestroyService.new(fork_owner_membership, current_user: private_project.owner).execute
            Sidekiq::Worker.drain_all

            valid_c_params[:start_branch] = 'master'
            valid_c_params[:branch] = new_branch_name
            valid_c_params[:start_project] = private_project.id
          end

          it 'returns a 404' do
            workhorse_body_upload(url, valid_c_params)

            expect(response).to have_gitlab_http_status(:not_found)
          end
        end

        context 'when the target project is not part of the fork network of start_project' do
          let(:unrelated_project) { create(:project, :public, :repository, maintainers: guest) }
          let(:url) { api("/projects/#{unrelated_project.id}/repository/commits", guest) }

          before do
            valid_c_params[:start_branch] = 'master'
            valid_c_params[:branch] = new_branch_name
            valid_c_params[:start_project] = public_project.id
          end

          it 'returns a 403' do
            workhorse_body_upload(url, valid_c_params)

            expect(response).to have_gitlab_http_status(:forbidden)
            expect(json_response['message'])
              .to eq("Project is not included in the fork network for #{public_project.full_name}")
          end
        end
      end

      context 'when posting to a forked project the user does not have write access' do
        let(:forked_project) { fork_project(public_project, user, namespace: user.namespace, repository: true) }
        let(:url) { api("/projects/#{forked_project.id}/repository/commits", guest) }

        before do
          valid_c_params[:start_branch] = 'master'
          valid_c_params[:branch] = new_branch_name
          valid_c_params[:start_project] = public_project.id
        end

        it 'returns a 403' do
          workhorse_body_upload(url, valid_c_params)

          expect(response).to have_gitlab_http_status(:forbidden)
        end
      end
    end

    context 'when start_project is the same as the current project' do
      before do
        valid_c_params[:start_project] = project.id
        valid_c_params[:start_branch] = 'master'
        valid_c_params[:branch] = "#{new_branch_name}-same-project"
      end

      it 'allows the commit and returns a 201', :sidekiq_might_not_need_inline do
        expect_request_with_status(201) { workhorse_body_upload(url, valid_c_params) }
          .to change { last_commit_id(project, valid_c_params[:branch]) }
          .and not_change { last_commit_id(project, valid_c_params[:start_branch]) }
      end
    end

    context 'when start_sha is provided' do
      let(:start_sha) { project.repository.commit.parent.sha }

      before do
        valid_c_params[:start_sha] = start_sha
        valid_c_params.delete(:start_branch)
      end

      it 'returns a 400 if start_branch is also provided' do
        valid_c_params[:start_branch] = 'master'
        workhorse_body_upload(url, valid_c_params)

        expect(response).to have_gitlab_http_status(:bad_request)
        expect(json_response['message']).to include('start_branch, start_sha are mutually exclusive')
      end

      it 'returns a 400 if branch already exists' do
        valid_c_params[:branch] = 'master'
        workhorse_body_upload(url, valid_c_params)

        expect(response).to have_gitlab_http_status(:bad_request)
        expect(json_response['message']).to eq("A branch called 'master' already exists. Switch to that branch in order to make changes")
      end

      it 'returns a 400 if start_sha does not exist' do
        valid_c_params[:start_sha] = '1' * 40
        workhorse_body_upload(url, valid_c_params)

        expect(response).to have_gitlab_http_status(:bad_request)
        expect(json_response['message']).to eq("Cannot find start_sha '#{valid_c_params[:start_sha]}'")
      end

      it 'returns a 400 if start_sha is not a full SHA' do
        valid_c_params[:start_sha] = start_sha.slice(0, 7)
        workhorse_body_upload(url, valid_c_params)

        expect(response).to have_gitlab_http_status(:bad_request)
        expect(json_response['message']).to eq("Invalid start_sha '#{valid_c_params[:start_sha]}'")
      end

      it 'uses the start_sha as parent commit and returns a 201' do
        expect_request_with_status(201) { workhorse_body_upload(url, valid_c_params) }
          .to change { last_commit_id(project, valid_c_params[:branch]) }
          .and not_change { last_commit_id(project, 'master') }

        last_commit = project.repository.find_branch(valid_c_params[:branch]).dereferenced_target
        expect(last_commit.parent_id).to eq(start_sha)
      end

      context 'when force is set to true and branch already exists' do
        before do
          valid_c_params[:force] = true
          valid_c_params[:branch] = 'master'
        end

        it 'uses the start_sha as parent commit and returns a 201' do
          expect_request_with_status(201) { workhorse_body_upload(url, valid_c_params) }
            .to change { last_commit_id(project, valid_c_params[:branch]) }

          last_commit = project.repository.find_branch(valid_c_params[:branch]).dereferenced_target
          expect(last_commit.parent_id).to eq(start_sha)
        end
      end
    end
  end

  context 'when authenticated with a token that has the ai_workflows scope' do
    let(:oauth_token) { create(:oauth_access_token, user: user, scopes: [:ai_workflows]) }
    let!(:url) { api("/projects/#{project_id}/repository/commits", user, oauth_access_token: oauth_token) }
    let(:params) { valid_c_params }

    it_behaves_like 'successfully creates the commit'
  end

  context 'rate limiting for large commit content' do
    context 'when file size is above threshold' do
      before do
        stub_const('Repositories::CommitsUploader::MAX_RATE_LIMITED_REQUEST_SIZE', 1.byte)
      end

      it 'applies rate limiting' do
        allow_next_instance_of(described_class) do |controller|
          expect(controller).to receive(:check_rate_limit!).with(:user_large_commit_request, scope: { user: user })
        end

        workhorse_body_upload(url, valid_c_params)
      end
    end

    it 'does not apply rate limiting when file size is below threshold' do
      allow_next_instance_of(described_class) do |controller|
        expect(controller).not_to receive(:check_rate_limit!)
      end

      workhorse_body_upload(url, valid_c_params)
    end
  end

  context 'with empty content' do
    let(:create_content) { '' }
    let(:params) { valid_c_params }

    it_behaves_like 'successfully creates the commit'
  end

  context 'with content encoding' do
    it 'defaults to text' do
      expect(::Files::MultiService).to receive(:new).with(
        anything, anything, a_hash_including(actions: array_including(hash_including(encoding: 'text')))
      )

      workhorse_body_upload(url, valid_c_params)
    end

    context 'base64 content encoding' do
      let(:valid_c_params) { super().tap { |p| p[:actions].first[:encoding] = 'base64' } }

      it 'uses base64' do
        expect(::Files::MultiService).to receive(:new).with(
          anything, anything, a_hash_including(actions: array_including(hash_including(encoding: 'base64')))
        )

        workhorse_body_upload(url, valid_c_params)
      end
    end
  end
end

RSpec.shared_examples 'commits API delete actions' do
  let(:message) { 'Deleted file' }

  let(:valid_d_params) do
    {
      branch: 'markdown',
      commit_message: message,
      actions: [
        {
          action: 'delete',
          file_path: file_to_delete
        }
      ]
    }
  end

  it 'an existing file in project repo' do
    workhorse_body_upload(url, valid_d_params)

    expect(response).to have_gitlab_http_status(:created)
    expect(json_response['title']).to eq(message)
  end

  it 'returns a 400 bad request if file does not exist' do
    workhorse_body_upload(url, valid_d_params)

    expect(response).to have_gitlab_http_status(:bad_request)
  end
end

RSpec.shared_examples 'commits API move actions' do
  let(:message) { 'Moved file' }
  let(:invalid_m_params) do
    {
      branch: 'feature',
      commit_message: message,
      actions: [
        {
          action: 'move',
          file_path: 'CHANGELOG',
          previous_path: 'VERSION',
          content: '6.7.0.pre'
        }
      ]
    }
  end

  let(:valid_m_params) do
    {
      branch: 'feature',
      commit_message: message,
      actions: [
        {
          action: 'move',
          file_path: file_path,
          previous_path: previous_path,
          content: '6.7.0.pre'
        }
      ]
    }
  end

  it 'an existing file in project repo' do
    workhorse_body_upload(url, valid_m_params)

    expect(response).to have_gitlab_http_status(:created)
    expect(json_response['title']).to eq(message)
  end

  it 'returns a 400 bad request if file does not exist' do
    workhorse_body_upload(url, invalid_m_params)

    expect(response).to have_gitlab_http_status(:bad_request)
  end
end

RSpec.shared_examples 'commits API update actions' do
  let(:message) { 'Updated file' }
  let(:content) { 'puts 8' }

  let(:invalid_u_params) do
    {
      branch: 'master',
      commit_message: message,
      actions: [
        {
          action: 'update',
          file_path: 'foo/bar.baz',
          content: content
        }
      ]
    }
  end

  let(:valid_u_params) do
    {
      branch: 'master',
      commit_message: message,
      actions: [
        {
          action: 'update',
          file_path: 'files/ruby/popen.rb',
          content: content
        }
      ]
    }
  end

  it 'an existing file in project repo' do
    workhorse_body_upload(url, valid_u_params)

    expect(response).to have_gitlab_http_status(:created)
    expect(json_response['title']).to eq(message)
  end

  it 'returns a 400 bad request if file does not exist' do
    workhorse_body_upload(url, invalid_u_params)

    expect(response).to have_gitlab_http_status(:bad_request)
  end

  context 'with empty content' do
    let(:content) { nil }

    it 'creates the commit' do
      workhorse_body_upload(url, valid_u_params)

      expect(response).to have_gitlab_http_status(:created)
      expect(json_response['title']).to eq(message)
    end
  end
end

RSpec.shared_examples 'commits API multiple operations' do
  let(:project) { create(:project, :repository, creator: user, path: 'my.project') }
  let(:message) { 'Multiple actions' }
  let(:invalid_mo_params) do
    {
      branch: 'master',
      commit_message: message,
      actions: [
        {
          action: 'create',
          file_path: 'files/ruby/popen.rb',
          content: 'puts 8'
        },
        {
          action: 'delete',
          file_path: 'doc/api/projects.md'
        },
        {
          action: 'move',
          file_path: 'CHANGELOG',
          previous_path: 'VERSION',
          content: '6.7.0.pre'
        },
        {
          action: 'update',
          file_path: 'foo/bar.baz',
          content: 'puts 8'
        },
        {
          action: 'chmod',
          file_path: 'files/ruby/popen.rb',
          execute_filemode: true
        }
      ]
    }
  end

  let(:valid_mo_params) do
    {
      branch: 'master',
      commit_message: message,
      actions: [
        {
          action: 'create',
          file_path: 'foo/bar/baz.txt',
          content: 'puts 8'
        },
        {
          action: 'delete',
          file_path: 'Gemfile.zip'
        },
        {
          action: 'move',
          file_path: 'VERSION.txt',
          previous_path: 'VERSION',
          content: '6.7.0.pre'
        },
        {
          action: 'update',
          file_path: 'files/ruby/popen.rb',
          content: 'puts 8'
        },
        {
          action: 'chmod',
          file_path: 'files/ruby/popen.rb',
          execute_filemode: true
        }
      ]
    }
  end

  it 'is committed as one in project repo and includes stats' do
    workhorse_body_upload(url, valid_mo_params)

    expect(response).to have_gitlab_http_status(:created)
    expect(json_response['title']).to eq(message)
    expect(json_response).to include 'stats'
  end

  it "doesn't include the commit stats when stats is false" do
    workhorse_body_upload(url, valid_mo_params.merge(stats: false))

    expect(response).to have_gitlab_http_status(:created)
    expect(json_response).not_to include 'stats'
  end

  it 'return a 400 bad request if there are any issues' do
    workhorse_body_upload(url, invalid_mo_params)

    expect(response).to have_gitlab_http_status(:bad_request)
  end
end

RSpec.shared_examples 'commits API chmod actions' do
  let(:message) { 'Chmod +x file' }
  let(:file_path) { 'files/ruby/popen.rb' }
  let(:execute_filemode) { true }
  let(:params) do
    {
      branch: 'master',
      commit_message: message,
      actions: [
        {
          action: 'chmod',
          file_path: file_path,
          execute_filemode: execute_filemode
        }
      ]
    }
  end

  it 'responds with success' do
    workhorse_body_upload(url, params)

    expect(response).to have_gitlab_http_status(:created)
    expect(json_response['title']).to eq(message)
  end

  context 'when execute_filemode is false' do
    let(:execute_filemode) { false }

    it 'responds with success' do
      workhorse_body_upload(url, params)

      expect(response).to have_gitlab_http_status(:created)
      expect(json_response['title']).to eq(message)
    end
  end

  context "when the file doesn't exists" do
    let(:file_path) { 'foo/bar.baz' }

    it "responds with 400" do
      workhorse_body_upload(url, params)

      expect(response).to have_gitlab_http_status(:bad_request)
      expect(json_response['message']).to eq("A file with this name doesn't exist")
    end
  end
end

RSpec.shared_examples 'commits API committing into a fork as a maintainer' do
  include_context 'merge request allowing collaboration'

  let(:project_id) { forked_project.id }

  def push_params(branch_name)
    {
      branch: branch_name,
      commit_message: 'Hello world',
      actions: [
        {
          action: 'create',
          file_path: 'foo/bar/baz.txt',
          content: 'puts 8'
        }
      ]
    }
  end

  it 'allows pushing to the source branch of the merge request', :sidekiq_might_not_need_inline do
    workhorse_body_upload(url, push_params('feature'))

    expect(response).to have_gitlab_http_status(:created)
  end

  it 'denies pushing to another branch' do
    workhorse_body_upload(url, push_params('other-branch'))

    expect(response).to have_gitlab_http_status(:forbidden)
  end
end

RSpec.shared_examples 'commits API does not filter content type in logs' do |content_type|
  let(:params) do
    {
      branch: 'master',
      commit_message: 'hello world',
      actions: [
        {
          action: 'create',
          file_path: 'foo/bar/baz.txt',
          content: 'puts 8'
        }
      ]
    }
  end

  it 'does not filter content-type in logs' do
    expect(::API::API::LOGGER).to receive(:info).with(
      hash_including(params: hash_including("Content-Type" => content_type))
    )

    workhorse_body_upload(url, params)
  end
end
