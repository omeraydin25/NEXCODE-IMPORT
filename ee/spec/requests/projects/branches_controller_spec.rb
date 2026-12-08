# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Projects::BranchesController, feature_category: :source_code_management do
  let_it_be_with_reload(:project) { create(:project, :small_repo) }

  let(:user) { project.first_owner }

  before do
    sign_in(user)
  end

  describe 'GET /:namespace/:project/-/branches' do
    context 'for mirrored projects with diverged branch' do
      before do
        create(:import_state, :mirror, :finished, project: project, last_successful_update_at: Time.current)

        allow_next_instance_of(Repository) do |repository|
          allow(repository).to receive(:diverged_from_upstream?).and_return(true)
        end
      end

      it 'renders the diverged from upstream badge' do
        get project_branches_path(project, state: 'all')

        expect(response).to have_gitlab_http_status(:ok)
        expect(response.body).to match(/diverged from upstream/)
      end
    end
  end
end
