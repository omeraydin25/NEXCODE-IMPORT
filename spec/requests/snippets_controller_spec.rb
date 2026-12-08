# frozen_string_literal: true

require 'spec_helper'

RSpec.describe SnippetsController, feature_category: :source_code_management do
  describe 'Current.organization resolution' do
    let_it_be(:snippet_organization) { create(:organization) }
    let_it_be(:snippet) { create(:personal_snippet, :public, :repository, organization: snippet_organization) }
    let_it_be(:user) { create(:user) }

    before do
      # Keep the application context readable after the request finishes
      allow(Labkit::Context).to receive(:pop)
    end

    def current_organization_id
      Gitlab::ApplicationContext.current['meta.organization_id']
    end

    it 'resolves the organization owning the snippet for a signed-out visitor', :aggregate_failures do
      get snippet_path(snippet)

      expect(response).to have_gitlab_http_status(:ok)
      expect(current_organization_id).to eq(snippet_organization.id)
    end

    it 'ignores a snippet id in the query string of a collection route', :aggregate_failures do
      sign_in(user)

      get new_snippet_path(id: snippet.id)

      expect(response).to have_gitlab_http_status(:ok)
      expect(current_organization_id).to eq(user.organization_id)
    end

    it 'resolves the organization owning the snippet on its notes', :aggregate_failures do
      sign_in(user)

      get snippet_notes_path(snippet), headers: { 'X-Last-Fetched-At' => '0' }

      expect(response).to have_gitlab_http_status(:ok)
      expect(current_organization_id).to eq(snippet_organization.id)
    end

    it 'resolves the organization owning the snippet on its raw blobs', :aggregate_failures do
      get snippet_blob_raw_path(snippet_id: snippet, ref: TestEnv::BRANCH_SHA['snippet/single-file'], path: 'file1')

      expect(response).to have_gitlab_http_status(:ok)
      expect(current_organization_id).to eq(snippet_organization.id)
    end

    context 'with a private snippet in an isolated organization' do
      let_it_be(:isolated_organization) { create(:organization, :isolated) }
      let_it_be(:author) { create(:user, organization: isolated_organization) }
      let_it_be(:private_snippet) do
        create(:personal_snippet, :private, author: author, organization: isolated_organization)
      end

      let(:organization_path_prefix) { "/o/#{isolated_organization.path}" }

      it 'does not reveal the organization to a signed-out visitor', :aggregate_failures do
        get snippet_path(private_snippet)

        expect(response).to have_gitlab_http_status(:redirect)
        expect(response.location).not_to include(organization_path_prefix)
        expect(current_organization_id).not_to eq(isolated_organization.id)
      end

      it 'does not reveal the organization to a user without access', :aggregate_failures do
        sign_in(user)

        get snippet_path(private_snippet)

        expect(response).to have_gitlab_http_status(:not_found)
        expect(response.body).not_to include(organization_path_prefix)
        expect(current_organization_id).to eq(user.organization_id)
      end

      it 'keeps admin mode for an admin', :aggregate_failures do
        stub_application_setting(admin_mode: true)
        admin = create(:admin)
        sign_in(admin)
        # Enter admin mode for real: the `:enable_admin_mode` tag stubs `admin_mode?` and skips the session.
        get new_admin_session_path
        post admin_session_path, params: { user: { password: admin.password } }

        get snippet_path(private_snippet)

        expect(response).to have_gitlab_http_status(:ok)
        expect(current_organization_id).to eq(isolated_organization.id)
      end

      it 'resolves the organization for the author', :aggregate_failures do
        sign_in(author)

        get snippet_path(private_snippet)

        expect(response).to have_gitlab_http_status(:ok)
        expect(current_organization_id).to eq(isolated_organization.id)
      end
    end
  end
end
