# frozen_string_literal: true

require 'spec_helper'
require 'mime/types'

RSpec.describe API::Commits, feature_category: :source_code_management do
  include WorkhorseHelpers

  let_it_be(:user) { create(:user) }
  let_it_be(:project) { create(:project, :repository, creator: user, path: 'my.project') }

  let(:project_id) { project.id }

  before do
    project.add_maintainer(user)
  end

  describe 'documented request body of POST /projects/:id/repository/commits' do
    def documented
      route = described_class.routes.find do |r|
        r.request_method == 'POST' && r.path.include?('/repository/commits(')
      end

      route.params.keys - %w[id file]
    end

    it 'lists the fields the handler keeps', :aggregate_failures do
      top_level = documented.reject { |key| key.include?('[') }
      action_fields = documented.filter_map { |key| key[/\Aactions\[(\w+)\]\z/, 1] }

      # allow_empty is read before the handler filters the fields.
      expect(top_level).to match_array(described_class::COMMIT_ATTRS.map(&:to_s) + ['allow_empty'])
      expect(action_fields).to match_array(described_class::COMMIT_ACTION_ATTRS.map(&:to_s))
    end
  end

  describe 'POST /projects/:id/repository/commits/authorize' do
    include_context 'workhorse headers'

    let(:url) { "/projects/#{project_id}/repository/commits/authorize" }

    subject(:request) { post api(url, user), headers: workhorse_headers }

    context 'with workhorse headers' do
      it 'authorizes the upload' do
        request

        expect(response).to have_gitlab_http_status(:ok)
        expect(response.media_type).to eq(Gitlab::Workhorse::INTERNAL_API_CONTENT_TYPE)
        expect(json_response['TempPath']).to be_present
        expect(json_response['MaximumSize']).to eq(300.megabytes)
      end

      it 'uses the correct upload path' do
        request

        expect(json_response['TempPath']).to eq(::Repositories::CommitsUploader.workhorse_local_upload_path)
      end
    end

    context 'without workhorse headers' do
      it 'returns forbidden' do
        post api(url, user)

        expect(response).to have_gitlab_http_status(:forbidden)
      end
    end

    context 'without an authenticated user' do
      let_it_be(:public_project) { create(:project, :public, :repository) }

      let(:url) { "/projects/#{public_project.id}/repository/commits/authorize" }

      subject(:request) { post api(url, nil), headers: workhorse_headers }

      it 'returns unauthorized' do
        request

        expect(response).to have_gitlab_http_status(:unauthorized)
      end
    end
  end

  describe 'POST /projects/:id/repository/commits' do
    include_context 'for workhorse body uploads'

    let!(:url) { api("/projects/#{project_id}/repository/commits", user) }

    context 'with an invalid encoding' do
      it 'returns bad request' do
        perform_workhorse_json_body_upload(url, "", params: { 'Content-Type': 'application/octet-stream' })

        expect(response).to have_gitlab_http_status(:bad_request)
        expect(json_response['message']).to include('Unsupported Content-Type: application/octet-stream')
      end
    end

    context 'when Workhorse did not rewrite the file param (route-matching bypass)' do
      let(:leaked_file) { Tempfile.new('leaked-commit-payload') }

      subject(:request) do
        post url, params: { file: '', 'file.path' => leaked_file.path }, headers: workhorse_headers
      end

      before do
        leaked_file.write(
          {
            branch: 'master', commit_message: 'leaked',
            actions: [{ action: 'create', file_path: "leaked-#{SecureRandom.hex}.rb", content: 'x' }]
          }.to_json
        )
        leaked_file.close
      end

      after do
        leaked_file.unlink
      end

      it 'does not read the attacker-supplied file.path param', :aggregate_failures do
        expect { request }.not_to change { project.repository.commit_count }

        expect(response).to have_gitlab_http_status(:bad_request)
        expect(response.body).not_to include('leaked')
      end
    end

    it_behaves_like 'authorizing granular token permissions', :create_commit do
      let(:url) { "/projects/#{project_id}/repository/commits" }
      let(:boundary_object) { project }

      let(:granular_commit_params) do
        {
          branch: 'master',
          commit_message: 'Created via granular PAT',
          actions: [
            {
              action: 'create',
              file_path: "files/test/granular-#{SecureRandom.hex(4)}.rb",
              content: 'puts 8'
            }
          ]
        }
      end

      let(:request) do
        workhorse_body_upload(
          api("/projects/#{project_id}/repository/commits", personal_access_token: pat),
          granular_commit_params
        )
      end

      before do
        project.add_developer(user)
      end
    end

    context 'for arbitrary local file read (security issue #627748)' do
      let_it_be(:public_project) { create(:project, :public, :repository) }

      let(:canary) { "SECRET-CANARY-627748-%%%\n" }
      let(:unsigned_upload_url) { api("/projects/#{public_project.id}/repository/commits", nil) }
      let(:non_existing_file_path) { '/tmp/this-file-does-not-exist-627748' }

      it_behaves_like 'rejects unsigned Workhorse upload metadata', :post

      it 'does not leak file contents in error messages', :aggregate_failures do
        authed_url = api("/projects/#{project_id}/repository/commits", user)

        perform_workhorse_json_body_upload(
          authed_url,
          "invalid %-encoding #{canary}",
          params: { 'Content-Type': 'application/x-www-form-urlencoded' }
        )

        expect(response).to have_gitlab_http_status(:bad_request)
        expect(response.body).not_to include('SECRET-CANARY-627748')
      end
    end
  end
end
