# frozen_string_literal: true

require 'spec_helper'
require 'mime/types'

RSpec.describe API::Commits, feature_category: :source_code_management do
  include ProjectForksHelper
  include SessionHelpers
  include WorkhorseHelpers

  let_it_be(:user) { create(:user) }
  let_it_be(:project) { create(:project, :repository, creator: user, path: 'my.project') }
  let_it_be(:guest) { create(:user, guest_of: project) }

  let(:project_id) { project.id }
  let(:group) { create(:group, :public) }
  let(:inherited_guest) { create(:user, guest_of: group) }

  before do
    project.add_maintainer(user)
  end

  describe 'POST /projects/:id/repository/commits' do
    include_context 'for workhorse body uploads'

    let_it_be(:file_path_sequencer) { FactoryBot::Sequence.new(:new_file_path) { |n| "files/test/#{n}.rb" } }
    let!(:url) { api("/projects/#{project_id}/repository/commits", user) }
    let(:params) do
      {
        branch: 'master',
        commit_message: 'message',
        actions: [
          {
            action: 'create',
            file_path: '/test.rb',
            content: 'puts 8'
          }
        ]
      }
    end

    context 'with json encoding' do
      it_behaves_like 'commits API param validations'
      it_behaves_like 'commits API update actions'
      it_behaves_like 'commits API multiple operations'
      it_behaves_like 'commits API chmod actions'
      it_behaves_like 'commits API committing into a fork as a maintainer'
      it_behaves_like 'commits API does not filter content type in logs', 'application/json'

      it 'creates the commit without stats and logs the failure when stats time out', :aggregate_failures do
        allow(Gitlab::Git::CommitStats).to receive(:new).and_raise(Gitlab::Git::CommandTimedOut)
        expect(Gitlab::ErrorTracking).to receive(:log_exception).with(
          instance_of(Gitlab::Git::CommandTimedOut), hash_including(project_id: project.id)
        ).once

        workhorse_body_upload(url, params.merge(stats: true))

        expect(response).to have_gitlab_http_status(:created)
        expect(json_response).not_to include('stats')
      end

      it 'returns a 400 bad request with invalid json' do
        perform_workhorse_json_body_upload(url, 'not valid json {')

        expect(response).to have_gitlab_http_status(:bad_request)
      end

      context 'for create actions' do
        let(:new_branch_name) { 'json-patch' }

        it_behaves_like 'commits API create actions'
      end

      context 'for delete actions' do
        let(:file_to_delete) { 'CONTRIBUTING.md' }

        it_behaves_like 'commits API delete actions'
      end

      context 'for move actions' do
        let(:file_path) { 'VERSION.txt' }
        let(:previous_path) { 'VERSION' }

        it_behaves_like 'commits API move actions'
      end

      context 'when the declared file size is below the actual file size' do
        it 'rate limits based on the actual file size' do
          body = params.to_json
          stub_const('Repositories::CommitsUploader::MAX_RATE_LIMITED_REQUEST_SIZE', body.bytesize - 1)

          allow_next_instance_of(described_class) do |controller|
            expect(controller).to receive(:check_rate_limit!).with(:user_large_commit_request, scope: { user: user })
          end

          perform_workhorse_json_body_upload(url, body, params: { 'file.size': 1 })
        end
      end

      context 'when the local file is not present' do
        it 'returns a bad request' do
          perform_workhorse_json_body_upload(url, params.to_json, params: { 'file.path': '' })

          expect(response).to have_gitlab_http_status(:bad_request)
        end
      end
    end
  end
end
