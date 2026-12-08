# frozen_string_literal: true

require 'spec_helper'

RSpec.describe API::Releases, :aggregate_failures, feature_category: :release_orchestration do
  let_it_be_with_reload(:project) { create(:project, :repository, :private) }
  let_it_be(:maintainer) { create(:user) }
  let_it_be(:developer) { create(:user) }

  before do
    project.add_maintainer(maintainer)
    project.add_developer(developer)
  end

  describe 'GET /projects/:id/releases/permalink/latest' do
    context 'when there is no release' do
      it 'returns not found' do
        get api("/projects/#{project.id}/releases/permalink/latest", maintainer)

        expect(response).to have_gitlab_http_status(:not_found)
      end

      it 'returns not found when using JOB-TOKEN auth' do
        job = create(:ci_build, :running, project: project, user: maintainer)

        get api("/projects/#{project.id}/releases/permalink/latest"), params: { job_token: job.token }

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end

    context 'when there are more than one release' do
      let!(:release_a) do
        create(
          :release,
          project: project,
          tag: 'v0.1',
          author: maintainer,
          description: 'This is v0.1',
          released_at: 3.days.ago
        )
      end

      let!(:release_b) do
        create(
          :release,
          project: project,
          tag: 'v0.2',
          author: maintainer,
          description: 'This is v0.2',
          released_at: 2.days.ago
        )
      end

      it_behaves_like 'authorizing granular token permissions', :read_release, expected_success_status: :redirect do
        let(:boundary_object) { project }
        let(:user) { developer }
        let(:request) do
          get api("/projects/#{project.id}/releases/permalink/latest", personal_access_token: pat)
        end
      end

      it_behaves_like 'enforcing job token policies', :read_releases, expected_success_status: :redirect,
        allow_public_access_for_enabled_project_features: [:repository, :releases] do
        let(:user) { developer }
        let(:request) do
          get api("/projects/#{source_project.id}/releases/permalink/latest"), params: { job_token: target_job.token }
        end
      end

      it 'redirects to the latest release tag' do
        get api("/projects/#{project.id}/releases/permalink/latest", maintainer)

        uri = URI(response.header["Location"])

        expect(response).to have_gitlab_http_status(:redirect)
        expect(uri.path).to eq("/api/v4/projects/#{project.id}/releases/#{release_b.tag}")
      end

      it 'redirects to the latest release tag when using JOB-TOKEN auth' do
        job = create(:ci_build, :running, project: project, user: maintainer)

        get api("/projects/#{project.id}/releases/permalink/latest"), params: { job_token: job.token }

        uri = URI(response.header["Location"])

        expect(response).to have_gitlab_http_status(:redirect)
        expect(uri.path).to eq("/api/v4/projects/#{project.id}/releases/#{release_b.tag}")
      end

      context 'when there are query parameters present' do
        it 'includes the query params on the redirection' do
          get api("/projects/#{project.id}/releases/permalink/latest", maintainer), params: { include_html_description: true, other_param: "aaa" }

          uri = URI(response.header["Location"])
          query_params = Rack::Utils.parse_nested_query(uri.query)

          expect(response).to have_gitlab_http_status(:redirect)
          expect(uri.path).to eq("/api/v4/projects/#{project.id}/releases/#{release_b.tag}")
          expect(query_params).to include({
            "include_html_description" => "true",
            "other_param" => "aaa"
          })
        end

        it 'discards the `order_by` query param' do
          get api("/projects/#{project.id}/releases/permalink/latest", maintainer), params: { order_by: 'something', other_param: "aaa" }

          uri = URI(response.header["Location"])
          query_params = Rack::Utils.parse_nested_query(uri.query)

          expect(response).to have_gitlab_http_status(:redirect)
          expect(uri.path).to eq("/api/v4/projects/#{project.id}/releases/#{release_b.tag}")
          expect(query_params).to include({
            "other_param" => "aaa"
          })
          expect(query_params).not_to include({
            "order_by" => "something"
          })
        end
      end

      context 'when downloading a release asset' do
        it 'redirects to the right endpoint keeping the suffix_path' do
          get api("/projects/#{project.id}/releases/permalink/latest/downloads/bin/example.exe", maintainer)

          uri = URI(response.header["Location"])

          expect(response).to have_gitlab_http_status(:redirect)
          expect(uri.path).to eq("/api/v4/projects/#{project.id}/releases/#{release_b.tag}/downloads/bin/example.exe")
        end
      end

      context 'when a relative URL is configured' do
        before do
          stub_config_setting(relative_url_root: '/gitlab-relative-url')
        end

        it 'includes the relative URL in the redirect' do
          get api("/projects/#{project.id}/releases/permalink/latest", maintainer)

          uri = URI(response.header["Location"])

          expect(response).to have_gitlab_http_status(:redirect)
          expect(uri.path).to eq("/gitlab-relative-url/api/v4/projects/#{project.id}/releases/#{release_b.tag}")
        end
      end
    end

    context 'when the tag name should be escaped' do
      let!(:release_c) do
        create(
          :release,
          project: project,
          tag: 'version/0.1',
          author: maintainer,
          description: 'This is v0.1',
          released_at: 3.days.ago
        )
      end

      it 'redirects to the latest release tag and encodes tag name' do
        get api("/projects/#{project.id}/releases/permalink/latest", maintainer)

        uri = URI(response.header["Location"])

        expect(response).to have_gitlab_http_status(:redirect)
        expect(uri.path).to eq("/api/v4/projects/#{project.id}/releases/version%2F0.1")
      end
    end
  end
end
