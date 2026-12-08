# frozen_string_literal: true

require 'spec_helper'

RSpec.describe API::SwiftProjectPackages, feature_category: :package_registry do
  include HttpBasicAuthHelpers

  let_it_be(:user) { create(:user) }
  let_it_be_with_reload(:project) { create(:project, :public) }
  let_it_be(:personal_access_token) { create(:personal_access_token, user: user) }

  let(:headers) { {} }
  let(:url) { "/projects/#{project.id}/packages/swift/mona/LinkedList" }

  subject(:request) { get api(url), headers: headers }

  # The finder lands in a later MR (https://gitlab.com/gitlab-org/gitlab/-/issues/12233);
  # until then the route authenticates and validates but reports every package as missing.
  describe 'GET /api/v4/projects/:id/packages/swift/:package_scope/:package_name' do
    context 'when the feature flag is disabled' do
      before do
        stub_feature_flags(package_registry_swift_support: false)
      end

      it 'is rejected before the route runs', :aggregate_failures do
        request

        expect(response).to have_gitlab_http_status(:not_found)
        expect(json_response['detail']).to eq('404 Not Found')
      end
    end

    context 'when the package registry is disabled for the instance' do
      before do
        stub_config(packages: { enabled: false })
      end

      it 'is rejected before the route runs', :aggregate_failures do
        request

        expect(response).to have_gitlab_http_status(:not_found)
        expect(json_response['detail']).to eq('404 Not Found')
      end
    end

    context 'when authenticated with access to the project' do
      let(:headers) { { 'Authorization' => "Bearer #{personal_access_token.token}" } }

      before_all do
        project.add_developer(user)
        create(:swift_package, project: project, name: 'mona.LinkedList', version: '1.0.0')
      end

      it 'reports the package as not found until the finder is wired in', :aggregate_failures do
        request

        expect(response).to have_gitlab_http_status(:not_found)
        expect(response.media_type).to eq('application/problem+json')
        expect(response.headers['Content-Version']).to eq('1')
        expect(json_response['detail']).to eq('package not found')
      end

      context 'with an invalid package identifier' do
        let(:url) { "/projects/#{project.id}/packages/swift/#{'a' * 40}/LinkedList" }

        it 'renders a 400 problem document', :aggregate_failures do
          request

          expect(response).to have_gitlab_http_status(:bad_request)
          expect(response.media_type).to eq('application/problem+json')
          expect(json_response['detail']).to eq('invalid package identifier')
        end
      end

      context 'with a .json suffix on the package name' do
        let(:url) { "/projects/#{project.id}/packages/swift/mona/LinkedList.json" }

        it 'strips the suffix and reports the package as not found', :aggregate_failures do
          request

          expect(response).to have_gitlab_http_status(:not_found)
          expect(json_response['detail']).to eq('package not found')
        end
      end
    end

    context 'when the basic-auth username does not match the token' do
      let(:headers) { basic_auth_header("#{user.username}-wrong", personal_access_token.token) }

      it_behaves_like 'returning response status', :unauthorized
    end

    it_behaves_like 'authorizing granular token permissions', :read_swift_package,
      expected_success_status: :not_found do
      let(:boundary_object) { project }
      let(:request) { get api(url), headers: basic_auth_header(user.username, pat.token) }

      before_all do
        project.add_developer(user)
      end
    end

    context 'with an anonymous user on a private project' do
      before do
        project.update_column(:visibility_level, Gitlab::VisibilityLevel::PRIVATE)
      end

      it_behaves_like 'returning response status', :unauthorized
    end

    it_behaves_like 'enforcing job token policies', :read_packages,
      expected_success_status: :not_found,
      allow_public_access_for_enabled_project_features: :package_registry do
      let(:headers) { { 'Authorization' => "Bearer #{target_job.token}" } }

      before_all do
        project.add_developer(user)
      end
    end
  end
end
