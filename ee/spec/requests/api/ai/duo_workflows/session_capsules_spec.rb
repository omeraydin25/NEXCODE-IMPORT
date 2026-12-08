# frozen_string_literal: true

require 'spec_helper'

RSpec.describe API::Ai::DuoWorkflows::SessionCapsules, :aggregate_failures, feature_category: :duo_agent_platform do
  include WorkhorseHelpers
  include_context 'workhorse headers'

  let_it_be(:group) { create(:group) }
  let_it_be(:project) { create(:project, group: group) }
  let_it_be(:user) { create(:user, developer_of: project) }
  let_it_be(:other_user) { create(:user, developer_of: project) }
  let_it_be(:workflow) { create(:duo_workflows_workflow, :input_required, project: project, user: user) }

  let_it_be(:owner_token) { create(:oauth_access_token, user: user, scopes: [:ai_workflows]) }

  let(:token) { owner_token }
  let(:capsules_path) { "/ai/duo_workflows/workflows/#{workflow.id}/capsules" }

  before do
    allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(true)
    allow_next_instance_of(::Ai::UserAuthorizer) do |authorizer|
      allow(authorizer).to receive_messages(allowed_to_use?: true, allowed_to_use_for_resource?: true)
    end
  end

  shared_examples 'a session capsule endpoint' do |success_status:|
    context 'with a composite identity token of a service account acting for the owner' do
      let_it_be(:service_account) do
        create(:user, :service_account, developer_of: project, composite_identity_enforced: true)
      end

      let(:token) do
        create(:oauth_access_token, user: service_account, scopes: ['ai_workflows', 'mcp', "user:#{user.id}"])
      end

      it 'resolves the caller to the owner' do
        request

        expect(response).to have_gitlab_http_status(success_status)
      end
    end

    context 'when another user requests the session' do
      let(:token) { create(:oauth_access_token, user: other_user, scopes: [:ai_workflows]) }

      it 'returns 404' do
        request

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end

    context 'without a token' do
      let(:token) { nil }

      it 'returns 401' do
        request

        expect(response).to have_gitlab_http_status(:unauthorized)
      end
    end

    context 'with a token that has neither the ai_workflows nor the api scope' do
      let(:token) { create(:oauth_access_token, user: user, scopes: [:read_user]) }

      it 'returns 403' do
        request

        expect(response).to have_gitlab_http_status(:forbidden)
      end
    end

    context 'when the session does not exist' do
      let(:capsules_path) { "/ai/duo_workflows/workflows/#{non_existing_record_id}/capsules" }

      it 'returns 404' do
        request

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end

    context 'when the session has no project' do
      let(:workflow) { create(:duo_workflows_workflow, :input_required, namespace: group, user: user) }

      before_all do
        group.add_developer(user)
      end

      before do
        allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(group, :duo_workflow).and_return(true)
      end

      it 'returns 404' do
        request

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end

    context 'when the duo_workflow_session_capsules feature flag is disabled' do
      before do
        stub_feature_flags(duo_workflow_session_capsules: false)
      end

      it 'returns 404' do
        request

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end

    context 'when the owner is no longer a member of the project' do
      let_it_be(:former_member) { create(:user) }

      let(:workflow) { create(:duo_workflows_workflow, :input_required, project: project, user: former_member) }
      let(:token) { create(:oauth_access_token, user: former_member, scopes: [:ai_workflows]) }

      it 'returns 403 and stores nothing' do
        expect { request }.not_to change { Ai::DuoWorkflows::SessionCapsule.count }

        expect(response).to have_gitlab_http_status(:forbidden)
      end

      context 'when the feature flag is disabled and the session keeps metadata only' do
        before do
          stub_feature_flags(duo_workflow_session_capsules: false)
          allow_next_found_instance_of(Ai::DuoWorkflows::Workflow) do |instance|
            allow(instance).to receive(:metadata_content_retention?).and_return(true)
          end
        end

        it 'returns a plain 403' do
          request

          expect(response).to have_gitlab_http_status(:forbidden)
          expect(json_response['message']).to eq('403 Forbidden')
        end
      end

      context 'when identity verification is required' do
        before do
          allow_next_instance_of(::Ai::UserAuthorizer) do |authorizer|
            allow(authorizer).to receive_messages(allowed_to_use?: true, allowed_to_use_for_resource?: true)
            allow(authorizer).to receive(:dap_identity_verification_required?).and_return(true)
          end
        end

        it 'returns 403 and names identity verification' do
          request

          expect(response).to have_gitlab_http_status(:forbidden)
          expect(json_response['message']).to include('Identity verification is required')
        end
      end
    end

    context 'when the group restricts access by IP address' do
      before do
        stub_licensed_features(group_ip_restriction: true)
        create(:ip_restriction, group: group, range: '192.168.0.0/24')
      end

      it 'returns 403 and says the IP restriction refused it' do
        expect { request }.not_to change { Ai::DuoWorkflows::SessionCapsule.count }

        expect(response).to have_gitlab_http_status(:forbidden)
        expect(response.headers[Ai::DuoWorkflows::RefusalReason::HEADER]).to eq('ip_restricted')
        expect(json_response['reason']).to eq('ip_restricted')
      end
    end

    context 'when the session keeps metadata only' do
      before do
        allow_next_found_instance_of(Ai::DuoWorkflows::Workflow) do |instance|
          allow(instance).to receive(:metadata_content_retention?).and_return(true)
        end
      end

      it 'returns 403 and stores nothing' do
        expect { request }.not_to change { Ai::DuoWorkflows::SessionCapsule.count }

        expect(response).to have_gitlab_http_status(:forbidden)
        expect(json_response['message']).to eq('403 Forbidden - Session keeps metadata only')
      end
    end
  end

  shared_examples 'rejecting an owner who can only read the session' do
    let_it_be(:auditor) { create(:user, :auditor) }

    let(:workflow) { create(:duo_workflows_workflow, :input_required, project: project, user: auditor) }
    let(:token) { create(:oauth_access_token, user: auditor, scopes: [:ai_workflows]) }

    before do
      stub_licensed_features(project_level_compliance_dashboard: true)
    end

    it 'returns 403 and stores nothing' do
      expect(Ability.allowed?(auditor, :read_duo_workflow, workflow)).to be(true)

      expect { request }.not_to change { Ai::DuoWorkflows::SessionCapsule.count }

      expect(response).to have_gitlab_http_status(:forbidden)
    end
  end

  shared_examples 'rejecting a session in a final status' do
    using RSpec::Parameterized::TableSyntax

    where(:status_trait) { %i[finished failed stopped] }

    with_them do
      let(:workflow) { create(:duo_workflows_workflow, status_trait, project: project, user: user) }

      it 'returns 422 and stores nothing' do
        expect { request }.not_to change { Ai::DuoWorkflows::SessionCapsule.count }

        expect(response).to have_gitlab_http_status(:unprocessable_entity)
        expect(json_response['message']).to include('cannot be resumed')
      end
    end
  end

  describe 'POST /ai/duo_workflows/workflows/:workflow_id/capsules/authorize' do
    subject(:request) do
      post api("#{capsules_path}/authorize", oauth_access_token: token), headers: workhorse_headers
    end

    it 'returns the Workhorse upload parameters' do
      request

      expect(response).to have_gitlab_http_status(:ok)
      expect(response.media_type).to eq(Gitlab::Workhorse::INTERNAL_API_CONTENT_TYPE)
      expect(json_response['TempPath']).to eq(Ai::DuoWorkflows::SessionCapsuleUploader.workhorse_local_upload_path)
      expect(json_response['MaximumSize']).to eq(Ai::DuoWorkflows::SessionCapsule::MAX_FILE_SIZE)
      expect(json_response['RemoteObject']).to be_nil
    end

    it 'rejects requests that bypassed Workhorse', :verify_workhorse_jwt do
      workhorse_headers.delete(Gitlab::Workhorse::INTERNAL_API_REQUEST_HEADER)

      request

      expect(response).to have_gitlab_http_status(:forbidden)
    end

    it_behaves_like 'a session capsule endpoint', success_status: :ok
    it_behaves_like 'rejecting an owner who can only read the session'
    it_behaves_like 'rejecting a session in a final status'
  end

  describe 'POST /ai/duo_workflows/workflows/:workflow_id/capsules' do
    let(:fixture_path) { 'ee/spec/fixtures/ai/duo_workflows/session_capsule.tar' }
    let(:file) { fixture_file_upload(fixture_path, 'application/x-tar') }
    let(:params) { { file: file } }

    subject(:request) do
      workhorse_finalize(
        api(capsules_path, oauth_access_token: token),
        method: :post,
        file_key: :file,
        params: params,
        headers: workhorse_headers,
        send_rewritten_field: true
      )
    end

    it 'stores the capsule', :freeze_time do
      expect { request }.to change { workflow.session_capsules.count }.by(1)

      capsule = workflow.session_capsules.last
      expect(response).to have_gitlab_http_status(:created)
      expect(json_response).to eq(
        'id' => capsule.id,
        'workflow_id' => workflow.id,
        'thread_ts' => nil,
        'size' => File.size(fixture_path),
        'created_at' => capsule.created_at.as_json,
        'expire_at' => Ai::DuoWorkflows::SessionCapsule::RETENTION_PERIOD.from_now.as_json,
        'download_url' => "http://#{Gitlab.config.gitlab.host}/api/v4/ai/duo_workflows/workflows/" \
          "#{workflow.id}/capsules/#{capsule.id}/download"
      )
      expect(capsule.namespace_id).to eq(project.project_namespace_id)
      expect(capsule.file.read).to eq(File.binread(fixture_path))
    end

    context 'with a thread_ts' do
      let(:params) { { file: file, thread_ts: 'thread-1' } }

      it 'stores it with the capsule' do
        request

        expect(response).to have_gitlab_http_status(:created)
        expect(json_response['thread_ts']).to eq('thread-1')
      end
    end

    context 'with a thread_ts longer than 255 characters' do
      let(:params) { { file: file, thread_ts: 'a' * 256 } }

      it 'returns 400' do
        request

        expect(response).to have_gitlab_http_status(:bad_request)
      end
    end

    context 'without a file' do
      let(:params) { {} }

      it 'returns 400' do
        request

        expect(response).to have_gitlab_http_status(:bad_request)
      end
    end

    context 'with a file name longer than 255 bytes' do
      before do
        allow(file).to receive(:original_filename).and_return("#{'a' * 256}.tar")
      end

      it 'returns 400 and stores nothing' do
        expect { request }.not_to change { Ai::DuoWorkflows::SessionCapsule.count }

        expect(response).to have_gitlab_http_status(:bad_request)
        expect(json_response['message']).to eq('400 Bad request - File name is too long')
      end
    end

    context 'with an empty file' do
      let(:empty_file) { Tempfile.new(['empty', '.tar']) }
      let(:file) { Rack::Test::UploadedFile.new(empty_file.path, 'application/x-tar') }

      after do
        empty_file.close!
      end

      it 'returns 400 and stores nothing' do
        expect { request }.not_to change { Ai::DuoWorkflows::SessionCapsule.count }

        expect(response).to have_gitlab_http_status(:bad_request)
      end
    end

    context 'with a file larger than the size cap' do
      before do
        allow_next_instance_of(UploadedFile) do |uploaded_file|
          allow(uploaded_file).to receive(:size).and_return(Ai::DuoWorkflows::SessionCapsule::MAX_FILE_SIZE + 1)
        end
      end

      it 'returns 400 and stores nothing' do
        expect { request }.not_to change { Ai::DuoWorkflows::SessionCapsule.count }

        expect(response).to have_gitlab_http_status(:bad_request)
        expect(json_response['message']['size']).to include(a_string_including('less than or equal to'))
      end
    end

    it 'rejects requests that bypassed Workhorse', :verify_workhorse_jwt do
      workhorse_headers.delete(Gitlab::Workhorse::INTERNAL_API_REQUEST_HEADER)

      request

      expect(response).to have_gitlab_http_status(:forbidden)
    end

    it_behaves_like 'a session capsule endpoint', success_status: :created
    it_behaves_like 'rejecting an owner who can only read the session'
    it_behaves_like 'rejecting a session in a final status'

    it_behaves_like 'authorizing granular token permissions', :update_duo_workflow,
      expected_success_status: :created do
      let(:boundary_object) { :user }
      let(:request) do
        workhorse_finalize(
          api(capsules_path, personal_access_token: pat),
          method: :post,
          file_key: :file,
          params: params,
          headers: workhorse_headers,
          send_rewritten_field: true
        )
      end
    end
  end

  context 'with stored capsules' do
    let_it_be(:old_capsule) { create(:duo_workflows_session_capsule, workflow: workflow, created_at: 3.hours.ago) }
    let_it_be(:new_capsule) do
      create(:duo_workflows_session_capsule, workflow: workflow, thread_ts: 'thread-2', created_at: 2.hours.ago)
    end

    let_it_be(:expired_capsule) do
      create(:duo_workflows_session_capsule, :expired, workflow: workflow, created_at: 1.hour.ago)
    end

    let_it_be(:other_workflow_capsule) { create(:duo_workflows_session_capsule) }

    describe 'GET /ai/duo_workflows/workflows/:workflow_id/capsules' do
      let(:params) { {} }

      subject(:request) { get api(capsules_path, oauth_access_token: token), params: params }

      it 'lists the capsules that have not expired, newest first' do
        request

        expect(response).to have_gitlab_http_status(:ok)
        expect(response).to include_pagination_headers
        expect(json_response.pluck('id')).to eq([new_capsule.id, old_capsule.id])
      end

      context 'with a thread_ts' do
        let(:params) { { thread_ts: 'thread-2' } }

        it 'lists only the capsules of that thread' do
          request

          expect(json_response.pluck('id')).to eq([new_capsule.id])
        end
      end

      it 'avoids N+1 queries' do
        control = ActiveRecord::QueryRecorder.new { get api(capsules_path, oauth_access_token: token) }

        create(:duo_workflows_session_capsule, workflow: workflow)

        expect { get api(capsules_path, oauth_access_token: token) }.not_to exceed_query_limit(control)
      end

      it_behaves_like 'a session capsule endpoint', success_status: :ok

      it_behaves_like 'authorizing granular token permissions', :read_duo_workflow do
        let(:boundary_object) { :user }
        let(:request) { get api(capsules_path, personal_access_token: pat) }
      end
    end

    describe 'GET /ai/duo_workflows/workflows/:workflow_id/capsules/:capsule_id/download' do
      let(:capsule_id) { 'latest' }

      subject(:request) do
        get api("#{capsules_path}/#{capsule_id}/download", oauth_access_token: token),
          headers: { 'X-Sendfile-Type' => 'X-Sendfile' }
      end

      it 'returns the newest capsule that has not expired' do
        request

        expect(response).to have_gitlab_http_status(:ok)
        expect(response.media_type).to eq('application/x-tar')
        expect(response.headers['Content-Disposition']).to include('attachment', 'capsule.tar')
        expect(response.headers['X-Sendfile']).to eq(new_capsule.file.path)
      end

      context 'with the ID of a capsule' do
        let(:capsule_id) { old_capsule.id }

        it 'returns that capsule' do
          request

          expect(response).to have_gitlab_http_status(:ok)
          expect(response.headers['X-Sendfile']).to eq(old_capsule.file.path)
        end
      end

      context 'with the ID of an expired capsule' do
        let(:capsule_id) { expired_capsule.id }

        it 'returns 404' do
          request

          expect(response).to have_gitlab_http_status(:not_found)
        end
      end

      context 'with the ID of a capsule of another session' do
        let(:capsule_id) { other_workflow_capsule.id }

        it 'returns 404' do
          request

          expect(response).to have_gitlab_http_status(:not_found)
        end
      end

      context 'when the session has no capsule that has not expired' do
        let(:workflow) { create(:duo_workflows_workflow, :input_required, project: project, user: user) }

        before do
          create(:duo_workflows_session_capsule, :expired, workflow: workflow)
        end

        it 'returns 404' do
          request

          expect(response).to have_gitlab_http_status(:not_found)
        end
      end

      context 'when the project repository is disabled' do
        before do
          # Merge requests and builds can't be more visible than the repository.
          ProjectFeature.find_by(project: project).update!(
            repository_access_level: ProjectFeature::DISABLED,
            merge_requests_access_level: ProjectFeature::DISABLED,
            builds_access_level: ProjectFeature::DISABLED
          )
        end

        it 'returns 403' do
          request

          expect(response).to have_gitlab_http_status(:forbidden)
        end
      end

      context 'when the capsule is in object storage' do
        before do
          stub_object_storage_uploader(
            config: Gitlab.config.duo_session_capsules.object_store,
            uploader: Ai::DuoWorkflows::SessionCapsuleUploader
          )
        end

        let!(:remote_capsule) { create(:duo_workflows_session_capsule, workflow: workflow) }
        let(:capsule_id) { remote_capsule.id }

        subject(:request) do
          get api("#{capsules_path}/#{capsule_id}/download", oauth_access_token: token), headers: workhorse_headers
        end

        it 'sends it through Workhorse instead of redirecting to the storage host' do
          expect(remote_capsule.file_store).to eq(ObjectStorage::Store::REMOTE)

          request

          expect(response).to have_gitlab_http_status(:ok)
          expect(response.headers[Gitlab::Workhorse::SEND_DATA_HEADER]).to start_with('send-url:')
          expect(response.headers['Location']).to be_nil
        end
      end

      context 'with a capsule_id that is neither an ID nor latest' do
        let(:capsule_id) { 'newest' }

        it 'returns 400' do
          request

          expect(response).to have_gitlab_http_status(:bad_request)
        end
      end

      it_behaves_like 'a session capsule endpoint', success_status: :ok

      it_behaves_like 'authorizing granular token permissions', :read_duo_workflow do
        let(:boundary_object) { :user }
        let(:request) { get api("#{capsules_path}/latest/download", personal_access_token: pat) }
      end
    end
  end
end
