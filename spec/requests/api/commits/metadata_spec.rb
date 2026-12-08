# frozen_string_literal: true

require 'spec_helper'
require 'mime/types'

RSpec.describe API::Commits, feature_category: :source_code_management do
  let_it_be(:user) { create(:user) }
  let_it_be(:project) { create(:project, :repository, creator: user, path: 'my.project') }

  let(:project_id) { project.id }
  let(:current_user) { nil }

  before do
    project.add_maintainer(user)
  end

  describe 'GET /projects/:id/repository/commits/:sha/refs' do
    let_it_be(:project) { create(:project, :public, :repository) }

    let(:tag) { project.repository.find_tag('v1.1.0') }
    let(:commit_id) { tag.dereferenced_target.id }
    let(:route) { "/projects/#{project_id}/repository/commits/#{commit_id}/refs" }

    context 'when ref does not exist' do
      let(:commit_id) { 'unknown' }

      it_behaves_like '404 response' do
        let(:request) { get api(route, current_user) }
        let(:message) { '404 Commit Not Found' }
      end
    end

    context 'when repository is disabled' do
      let(:project) { create(:project, :repository, creator: user, path: 'my.project') }

      include_context 'disabled repository'

      it_behaves_like '404 response' do
        let(:request) { get api(route, current_user) }
      end
    end

    context 'for a valid commit' do
      it 'returns all refs with no scope' do
        get api(route, current_user), params: { per_page: 100 }

        refs = project.repository.branch_names_contains(commit_id).map { |name| ['branch', name] }
        refs.concat(project.repository.tag_names_contains(commit_id).map { |name| ['tag', name] })

        expect(response).to have_gitlab_http_status(:ok)
        expect(response).to include_limited_pagination_headers
        expect(json_response).to be_an Array
        expect(json_response.filter_map { |r| [r['type'], r['name']] }).to eq(refs)
      end

      it 'returns all refs' do
        get api(route, current_user), params: { type: 'all', per_page: 100 }

        refs = project.repository.branch_names_contains(commit_id).map { |name| ['branch', name] }
        refs.concat(project.repository.tag_names_contains(commit_id).map { |name| ['tag', name] })

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response.filter_map { |r| [r['type'], r['name']] }).to eq(refs)
      end

      it 'returns the branch refs' do
        get api(route, current_user), params: { type: 'branch', per_page: 100 }

        refs = project.repository.branch_names_contains(commit_id).map { |name| ['branch', name] }

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response.filter_map { |r| [r['type'], r['name']] }).to eq(refs)
      end

      it 'returns the tag refs' do
        get api(route, current_user), params: { type: 'tag', per_page: 100 }

        refs = project.repository.tag_names_contains(commit_id).map { |name| ['tag', name] }

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response.filter_map { |r| [r['type'], r['name']] }).to eq(refs)
      end

      it 'applies per_page limit to Gitaly calls' do
        expect_next_instance_of(Gitlab::Repositories::ContainingCommitFinder, project.repository, commit_id, limit: 51, type: 'all') do |finder|
          expect(finder).to receive(:execute).and_call_original
        end

        get api(route, current_user), params: { type: 'all', per_page: 50 }
        expect(response).to have_gitlab_http_status(:ok)

        expect(response).to include_limited_pagination_headers
        expect(response.headers).not_to include('X-Total', 'X-Total-Pages')
        expected_page_number = 2
        expect(response).to include_offset_url_params_in_next_link(expected_page_number)
      end

      context 'when second page is requested' do
        it 'fetches enough records to display the second page' do
          expect_next_instance_of(Gitlab::Repositories::ContainingCommitFinder, project.repository, commit_id, limit: 101, type: 'all') do |finder|
            expect(finder).to receive(:execute).and_call_original
          end

          get api(route, current_user), params: { type: 'all', per_page: 50, page: 2 }
          expect(response).to have_gitlab_http_status(:ok)
        end

        it 'returns correct response headers for last page' do
          expect_next_instance_of(Gitlab::Repositories::ContainingCommitFinder, project.repository, commit_id, limit: 101, type: 'all') do |finder|
            expect(finder).to receive(:execute).and_call_original
          end

          get api(route, current_user), params: { type: 'all', per_page: 50, page: 2 }
          expect(response).to have_gitlab_http_status(:ok)

          expect(response.headers).not_to include('X-Total', 'X-Total-Pages')
          expect(response.headers['Link']).not_to include('rel="next"')
          expect(response.headers['Link']).to include('rel="prev"')
          expect(response.headers['x-next-page']).to eq('')
          expect(response.headers['x-prev-page']).to include('1')
        end
      end
    end

    it_behaves_like 'authorizing granular token permissions', :read_commit_ref do
      let(:boundary_object) { project }
      let(:request) do
        get api(route, personal_access_token: pat)
      end
    end

    it_behaves_like 'enforcing job token policies', :read_repositories,
      allow_public_access_for_enabled_project_features: [:repository] do
      let(:request) do
        get api(route), params: { job_token: target_job.token }
      end
    end
  end

  describe 'GET /projects/:id/repository/commits/:sha/sequence' do
    let(:current_user) { user }
    let(:commit) { project.repository.commit }
    let(:commit_id) { commit.id }
    let(:route) { "/projects/#{project_id}/repository/commits/#{commit_id}/sequence" }

    it_behaves_like 'authorizing granular token permissions', :read_commit_sequence do
      let(:boundary_object) { project }
      let(:request) do
        get api(route, personal_access_token: pat)
      end
    end

    context 'when commit does not exist' do
      let(:commit_id) { 'unknown' }

      it_behaves_like '404 response' do
        let(:request) { get api(route, current_user) }
        let(:message) { '404 Commit Not Found' }
      end
    end

    context 'when commit exists' do
      it 'returns correct JSON' do
        expected_count = project.repository.count_commits(revisions: commit_id, first_parent: false)

        get api(route, current_user)

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response['count']).to eq(expected_count)
      end
    end

    context 'when commit exists first-parent' do
      let(:route) { "/projects/#{project_id}/repository/commits/#{commit_id}/sequence?first_parent=true" }

      it 'returns correct JSON' do
        expected_count = project.repository.count_commits(revisions: commit_id, first_parent: true)

        get api(route, current_user)

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response['count']).to eq(expected_count)
      end
    end
  end

  describe 'GET /projects/:id/repository/commits/:sha/merge_requests' do
    let_it_be(:project) { create(:project, :repository, :private) }

    let(:merged_mr) { create(:merge_request, source_project: project, source_branch: 'master', target_branch: 'feature') }
    let(:commit) { merged_mr.merge_request_diff.commits.last }

    it_behaves_like 'enforcing job token policies', :read_repositories,
      allow_public_access_for_enabled_project_features: [:repository, :merge_requests] do
      let(:request) do
        get api("/projects/#{project.id}/repository/commits/#{commit.id}/merge_requests"),
          params: { job_token: target_job.token }
      end
    end

    def perform_request(user)
      get api("/projects/#{project.id}/repository/commits/#{commit.id}/merge_requests", user)
    end

    it 'returns the correct merge request' do
      perform_request(user)

      expect(response).to have_gitlab_http_status(:ok)
      expect(response).to include_limited_pagination_headers
      expect(json_response.length).to eq(1)
      expect(json_response[0]['id']).to eq(merged_mr.id)
    end

    it 'returns 403 for an unauthorized user' do
      project.add_guest(user)

      perform_request(user)

      expect(response).to have_gitlab_http_status(:forbidden)
    end

    it 'responds 404 when the commit does not exist' do
      get api("/projects/#{project.id}/repository/commits/a7d26f00c35b/merge_requests", user)

      expect(response).to have_gitlab_http_status(:not_found)
    end

    context 'public project' do
      let_it_be(:project) { create(:project, :repository, :public, :merge_requests_private) }

      let(:non_member) { create(:user) }

      it 'responds 403 when only members are allowed to read merge requests' do
        perform_request(non_member)

        expect(response).to have_gitlab_http_status(:forbidden)
      end
    end

    it 'returns multiple merge requests without N + 1' do
      perform_request(user)

      control = ActiveRecord::QueryRecorder.new { perform_request(user) }

      # 5 queries are intermittently seen to update user_preferences, and select scan_result_policy_violations
      query_buffer = 5

      # Make query_buffer + 1 new merge requests to ensure an n + 1 introduces more than query_buffer queries
      (query_buffer + 1).times do
        create(:merge_request, :closed, source_project: project, source_branch: 'master', target_branch: 'feature')
      end

      expect { perform_request(user) }.not_to exceed_query_limit(control).with_threshold(query_buffer)
    end

    context 'merge-requests filtered by state' do
      it 'returns the correct opened merge-request' do
        get api("/projects/#{project.id}/repository/commits/#{commit.id}/merge_requests?state=opened", user)

        expect(response).to have_gitlab_http_status(:ok)
        expect(response).to include_limited_pagination_headers
        expect(json_response.length).to eq(1)
        expect(json_response[0]['id']).to eq(merged_mr.id)
      end

      it 'does not found closed merge-request' do
        get api("/projects/#{project.id}/repository/commits/#{commit.id}/merge_requests?state=closed", user)

        expect(response).to have_gitlab_http_status(:ok)
        expect(response).to include_limited_pagination_headers
        expect(json_response.length).to eq(0)
      end
    end

    it_behaves_like 'authorizing granular token permissions', :read_commit_merge_request do
      let(:boundary_object) { project }
      let(:request) do
        get api("/projects/#{project.id}/repository/commits/#{commit.id}/merge_requests", personal_access_token: pat)
      end
    end
  end

  describe 'GET /projects/:id/repository/commits/:sha/signature' do
    let_it_be(:project) { create(:project, :repository, :public) }
    let(:project_id) { project.id }
    let(:commit_id) { project.repository.commit.id }
    let(:route) { "/projects/#{project_id}/repository/commits/#{commit_id}/signature" }

    context 'when commit does not exist' do
      let(:commit_id) { 'unknown' }

      it_behaves_like '404 response' do
        let(:request) { get api(route, current_user) }
        let(:message) { '404 Commit Not Found' }
      end
    end

    context 'unsigned commit' do
      it_behaves_like '404 response' do
        let(:request) { get api(route, current_user) }
        let(:message) { '404 Signature Not Found' }
      end
    end

    context 'gpg signed commit' do
      let!(:commit) { project.commit(GpgHelpers::SIGNED_COMMIT_SHA) }
      let(:commit_id) { commit.id }

      it 'returns correct JSON' do
        get api(route, current_user)

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response['signature_type']).to eq('PGP')
        expect(json_response['gpg_key_id']).to eq(commit.signature.gpg_key_id)
        expect(json_response['gpg_key_subkey_id']).to eq(commit.signature.gpg_key_subkey_id)
        expect(json_response['gpg_key_primary_keyid']).to eq(commit.signature.gpg_key_primary_keyid)
        expect(json_response['verification_status']).to eq(commit.signature.verification_status)
      end
    end

    context 'x509 signed commit' do
      let(:commit_id) { '189a6c924013fc3fe40d6f1ec1dc20214183bc97' }
      let!(:commit) { project.commit(commit_id) }

      it 'returns correct JSON' do
        get api(route, current_user)

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response['signature_type']).to eq('X509')
        expect(json_response['verification_status']).to eq(commit.signature.verification_status)
        expect(json_response['x509_certificate']['id']).to eq(commit.signature.x509_certificate.id)
        expect(json_response['x509_certificate']['subject']).to eq(commit.signature.x509_certificate.subject)
        expect(json_response['x509_certificate']['subject_key_identifier']).to eq(commit.signature.x509_certificate.subject_key_identifier)
        expect(json_response['x509_certificate']['email']).to eq(commit.signature.x509_certificate.email)
        expect(json_response['x509_certificate']['serial_number']).to eq(commit.signature.x509_certificate.serial_number)
        expect(json_response['x509_certificate']['certificate_status']).to eq(commit.signature.x509_certificate.certificate_status)
        expect(json_response['x509_certificate']['x509_issuer']['id']).to eq(commit.signature.x509_certificate.x509_issuer.id)
        expect(json_response['x509_certificate']['x509_issuer']['subject']).to eq(commit.signature.x509_certificate.x509_issuer.subject)
        expect(json_response['x509_certificate']['x509_issuer']['subject_key_identifier']).to eq(commit.signature.x509_certificate.x509_issuer.subject_key_identifier)
        expect(json_response['x509_certificate']['x509_issuer']['crl_url']).to eq(commit.signature.x509_certificate.x509_issuer.crl_url)
        expect(json_response['commit_source']).to eq('gitaly')
      end
    end

    context 'with ssh signed commit' do
      let_it_be_with_reload(:project) { create(:project, :repository, :public, :in_group) }

      let(:commit_id) { '7b5160f9bb23a3d58a0accdbe89da13b96b1ece9' }
      let!(:commit) { project.commit(commit_id) }

      context 'when key belonging to author does not exist' do
        it 'returns data without key' do
          get api(route, current_user)

          expect(response).to have_gitlab_http_status(:ok)
          expect(json_response['signature_type']).to eq('SSH')
          expect(json_response['verification_status']).to eq(commit.signature.verification_status)
          expect(json_response['key']).to be_nil
          expect(json_response['commit_source']).to eq('gitaly')
        end
      end

      context 'when key belonging to author exists' do
        let(:user) { create(:user, email: commit.committer_email) }
        let!(:key) { create(:key, user: user, key: extract_public_key_from_commit(commit), expires_at: 2.days.from_now) }

        def extract_public_key_from_commit(commit)
          ssh_commit = Gitlab::Ssh::Commit.new(commit)
          signature_data = ::SSHData::Signature.parse_pem(ssh_commit.signature_text)
          signature_data.public_key.openssh
        end

        it 'returns data including key' do
          get api(route, current_user)

          expect(response).to have_gitlab_http_status(:ok)
          expect(json_response['signature_type']).to eq('SSH')
          expect(json_response['verification_status']).to eq(commit.signature.verification_status)
          expect(json_response['key']['id']).to eq(key.id)
          expect(json_response['key']['title']).to eq(key.title)
          expect(json_response['key']['key']).to eq(key.publishable_key)
          expect(Time.parse(json_response['key']['created_at'])).to be_like_time(key.created_at)
          expect(Time.parse(json_response['key']['expires_at'])).to be_like_time(key.expires_at)
          expect(json_response['commit_source']).to eq('gitaly')
        end
      end

      it_behaves_like 'authorizing granular token permissions', :read_commit_signature do
        let(:boundary_object) { project }
        let(:user) { create(:user, email: commit.committer_email) }
        let(:request) do
          get api(route, personal_access_token: pat)
        end
      end
    end
  end
end
