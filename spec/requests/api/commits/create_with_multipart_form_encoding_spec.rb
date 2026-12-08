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

    context 'with multipart form encoding' do
      let(:body_encoding) { :multipart_form }

      it_behaves_like 'commits API param validations'
      it_behaves_like 'commits API update actions'
      it_behaves_like 'commits API multiple operations'
      it_behaves_like 'commits API chmod actions'
      it_behaves_like 'commits API committing into a fork as a maintainer'
      it_behaves_like 'commits API does not filter content type in logs', 'multipart/form-data; boundary=XXX'

      context 'for create actions' do
        let(:new_branch_name) { 'multipart-form-patch' }

        it_behaves_like 'commits API create actions'
      end

      context 'for delete actions' do
        let(:file_to_delete) { 'MAINTENANCE.md' }

        it_behaves_like 'commits API delete actions'
      end

      context 'for move actions' do
        let(:file_path) { 'PROCESS.txt' }
        let(:previous_path) { 'PROCESS.md' }

        it_behaves_like 'commits API move actions'
      end

      context 'with a file upload' do
        let(:file) do
          Tempfile.new('name').tap do |f|
            f.write('file content')
          end
        end

        let(:params) { super().merge(actions: [{ action: 'create', file_path: '/test.rb', content: file }]) }

        it 'returns bad request' do
          workhorse_body_upload(url, params)

          expect(response).to have_gitlab_http_status(:bad_request)
          msg = "400 Bad request - This endpoint does not support form encoded file uploads"
          expect(json_response['message']).to eq(msg)
        end
      end
    end
  end
end
