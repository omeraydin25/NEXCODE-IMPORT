# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Projects::FindFileController, feature_category: :source_code_management do
  let_it_be(:user) { create(:user) }
  let_it_be(:project) { create(:project, :small_repo, maintainers: user) }

  before do
    sign_in(user)
  end

  describe 'GET /:namespace/:project/-/find_file/:id' do
    before do
      get project_find_file_path(project, id)
    end

    context 'with a valid branch' do
      let(:id) { 'master' }

      it { expect(response).to have_gitlab_http_status(:ok) }
    end

    context 'with an invalid branch' do
      let(:id) { 'invalid-branch' }

      it { expect(response).to have_gitlab_http_status(:not_found) }
    end
  end

  describe 'GET /:namespace/:project/-/files/:id' do
    def go
      get project_files_path(project, id), as: :json
    end

    context 'with a valid branch' do
      let(:id) { 'master' }

      it 'returns an array of file path list' do
        go

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response).not_to be_nil
        expect(json_response.length).to be >= 0
      end
    end

    context 'with an invalid branch' do
      let(:id) { 'invalid-branch' }

      it 'responds with status 404' do
        go

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end
  end
end
