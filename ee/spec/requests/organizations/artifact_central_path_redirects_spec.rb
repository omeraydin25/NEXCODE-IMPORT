# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Organization Artifact Registry path redirects', feature_category: :artifact_registry do
  using RSpec::Parameterized::TableSyntax

  let_it_be(:organization) { create(:organization) }

  let(:org) { "/o/#{organization.path}/-" }

  where(:old_path, :new_path) do
    'artifact_registry'                                 | 'artifact_central'
    'artifact_registry/acme/repositories'               | 'artifact_central/acme/repositories'
    'artifact_registry/acme/repositories/42/versions/7' | 'artifact_central/acme/repositories/42/versions/7'
    'artifact_registry/acme/trash'                      | 'artifact_central/acme/trash'
    'settings/artifact_registry'                        | 'settings/artifact_central'
    'access/artifact-registry'                          | 'access/artifact-central'
  end

  with_them do
    it 'redirects permanently to the new path', :aggregate_failures do
      get "#{org}/#{old_path}"

      expect(response).to have_gitlab_http_status(:moved_permanently)
      expect(response.location).to eq("http://www.example.com#{org}/#{new_path}")
    end

    it 'keeps the query string', :aggregate_failures do
      get "#{org}/#{old_path}?search=foo&sort=name_asc"

      expect(response).to have_gitlab_http_status(:moved_permanently)
      expect(response.location).to eq("http://www.example.com#{org}/#{new_path}?search=foo&sort=name_asc")
    end
  end

  context 'with a crafted tail that looks like a host' do
    where(:tail) do
      ['//evil.example.com', '/%2F%2Fevil.example.com']
    end

    with_them do
      it 'stays on the same host', :aggregate_failures do
        get "#{org}/artifact_registry#{tail}"

        expect(response).to have_gitlab_http_status(:moved_permanently)
        expect(response.location).to start_with("http://www.example.com#{org}/artifact_central")
      end
    end
  end

  context 'when GitLab is served from a relative URL root' do
    it 'keeps the root in the redirect', :aggregate_failures do
      get "#{org}/artifact_registry/acme/repositories?search=foo", env: { 'SCRIPT_NAME' => '/gitlab' }

      expect(response).to have_gitlab_http_status(:moved_permanently)
      expect(response.location)
        .to eq("http://www.example.com/gitlab#{org}/artifact_central/acme/repositories?search=foo")
    end
  end

  # The integration session rejects malformed URLs before the app sees them, so call the router
  # directly. A routing error renders as a 404, not the 500 an invalid URI would give.
  context 'with a malformed URL' do
    where(:old_path, :query_string) do
      'artifact_registry/%zz'                   | ''
      'artifact_registry/acme/repositories/a[b' | ''
      'settings/artifact_registry'              | 'q=%zz'
    end

    with_them do
      it 'raises a routing error' do
        env = Rack::MockRequest.env_for('http://www.example.com/')
        env['PATH_INFO'] = "#{org}/#{old_path}"
        env['QUERY_STRING'] = query_string

        expect { Rails.application.routes.call(env) }.to raise_error(ActionController::RoutingError)
      end
    end
  end

  # recognize_path skips redirect endpoints, so only a request shows the redirect stays GET-only.
  it 'does not redirect non-GET requests', :aggregate_failures do
    %w[artifact_registry/acme/repositories settings/artifact_registry access/artifact-registry].each do |old_path|
      expect { post "#{org}/#{old_path}" }.to raise_error(ActionController::RoutingError)
    end
  end
end
