# frozen_string_literal: true

require 'spec_helper'

RSpec.describe API::Ci::Catalog, feature_category: :pipeline_composition do
  include HttpBasicAuthHelpers

  let_it_be(:user, freeze: false) { create(:user) }
  let_it_be(:project, freeze: false) { create(:project, :public, :catalog_resource_with_components) }
  let_it_be(:catalog_resource) { create(:ci_catalog_resource, project: project) }
  let_it_be(:release, freeze: false) do
    create(:release, project: project, sha: project.repository.root_ref_sha, author: user)
  end

  let(:metadata) do
    {
      components: [
        { name: 'hello-component', spec: { inputs: { hello: nil } }, component_type: 'template' },
        { name: 'world-component', spec: { inputs: { world: { default: 'abc' } } }, component_type: 'template' }
      ]
    }
  end

  describe 'POST /projects/:id/catalog/publish' do
    let(:url) { "/projects/#{project.id}/catalog/publish" }

    subject(:publish) do
      post api(url, user), params: { version: release.tag, metadata: metadata }
    end

    it_behaves_like 'enforcing job token policies', :admin_releases do
      before_all do
        project.add_developer(user)
      end

      let(:request) do
        post api(url), params: { version: release.tag, metadata: metadata, job_token: target_job.token }
      end
    end

    context 'when the project does not exist' do
      let(:url) { "/projects/invalid-path/catalog/publish" }

      it 'returns a 404 response' do
        publish

        expect(response).to have_gitlab_http_status(:not_found)
        expect(json_response['message']).to eq('404 Project Not Found')
      end
    end

    context 'when the user is not authorized to project' do
      it 'returns a 403 response' do
        publish

        expect(response).to have_gitlab_http_status(:forbidden)
        expect(json_response['message']).to eq('403 Forbidden')
      end
    end

    context 'when the user is not authorized to update the release' do
      before_all do
        project.add_guest(user)
      end

      it 'returns a 403 response' do
        publish

        expect(response).to have_gitlab_http_status(:forbidden)
        expect(json_response['message']).to eq('403 Forbidden')
      end
    end

    context 'when the user is authorized as developer' do
      before_all do
        project.add_developer(user)
      end

      it 'returns a success response' do
        publish

        expect(response).to have_gitlab_http_status(:created)

        expect(json_response['catalog_url']).to eq(
          "http://localhost/explore/catalog/#{project.full_path}"
        )
      end

      it 'publishes the release to the catalog' do
        expect do
          expect do
            publish
          end.to change { project.catalog_resource_versions.count }.by(1)
        end.to change { project.ci_components.count }.by(2)

        release = project.releases.last
        version = project.catalog_resource_versions.last
        components = project.ci_components.last(2)

        expect(version.release).to eq(release)
        expect(version.name).to eq(release.tag)
        expect(components.map(&:name)).to match_array(%w[hello-component world-component])
        expect(components.map(&:spec)).to match_array(
          [
            { 'inputs' => { 'hello' => nil }, 'inputs_order' => ['hello'] },
            { 'inputs' => { 'world' => { 'default' => 'abc' } }, 'inputs_order' => ['world'] }
          ]
        )
        expect(components.map(&:component_type)).to all(eq('template'))
      end

      it_behaves_like 'authorizing granular token permissions', :publish_catalog_version do
        let(:boundary_object) { project }
        let(:request) do
          post api(url, personal_access_token: pat), params: { version: release.tag, metadata: metadata }
        end
      end

      context 'when the release was already published' do
        before do
          post api(url, user), params: { version: release.tag, metadata: metadata }
        end

        it 'returns an error response' do
          publish

          expect(response).to have_gitlab_http_status(:unprocessable_entity)
          expect(json_response['message']).to eq('Release has already been published')
        end

        context 'when the ci_release_cli_catalog_publish_option feature flag is disabled' do
          before do
            stub_feature_flags(ci_release_cli_catalog_publish_option: false)
          end

          it 'returns the existing version without publishing it again' do
            expect { publish }.not_to change { project.catalog_resource_versions.count }

            expect(response).to have_gitlab_http_status(:created)
            expect(json_response['catalog_url']).to eq(
              "http://localhost/explore/catalog/#{project.full_path}"
            )
          end
        end
      end

      context 'when the ci_release_cli_catalog_publish_option feature flag is disabled' do
        before do
          stub_feature_flags(ci_release_cli_catalog_publish_option: false)
        end

        it 'publishes the release to the catalog' do
          expect { publish }.to change { project.catalog_resource_versions.count }.by(1)

          expect(response).to have_gitlab_http_status(:created)
        end
      end

      context 'when the release author is different' do
        let(:release) { create(:release, project: project, sha: project.repository.root_ref_sha) }

        it 'returns a 403 response' do
          publish

          expect(response).to have_gitlab_http_status(:unprocessable_entity)
          expect(json_response['message']).to eq('Published by must be the same as the release author')
        end
      end

      context 'when the release does not exist' do
        let(:release) { create(:release) }

        it 'returns a 404 response' do
          publish

          expect(response).to have_gitlab_http_status(:not_found)
          expect(json_response['message']).to eq('404 Not found')
        end
      end
    end
  end

  context 'with bundled components' do
    let_it_be_with_reload(:bundled_project) { create(:project, :public) }
    let_it_be(:bundled_catalog_resource) do
      create(:ci_catalog_resource, project: bundled_project, verification_level: :gitlab_maintained)
    end

    let_it_be(:bundled_resource) do
      create(:ci_catalog_bundled_resource, server_fqdn: Gitlab.config.gitlab.server_fqdn,
        full_path: bundled_project.full_path, name: 'Bundled', description: 'Bundled components')
    end

    let_it_be(:bundled_version) do
      create(:ci_catalog_bundled_resource_version, bundled_resource: bundled_resource, semver: '1.2.0',
        released_at: Time.zone.parse('2026-11-18 12:00:00'), readme: '# Bundled')
    end

    let_it_be(:build_component) do
      create(:ci_catalog_bundled_resource_component, version: bundled_version, name: 'build',
        spec: { inputs: { stage: { default: 'test' } } }).tap do |component|
        component.file = CarrierWaveStringFile.new_file(file_content: '{"format_version":1}', filename: 'build',
          content_type: 'application/json')
        component.file_sha256 = Base64.strict_encode64(Digest::SHA256.digest('{"format_version":1}'))
        component.save!
      end
    end

    let_it_be(:test_component) do
      create(:ci_catalog_bundled_resource_component, version: bundled_version, name: 'test',
        file_sha256: Base64.strict_encode64(Digest::SHA256.digest('test')))
    end

    let(:natural_key) do
      { server_fqdn: Gitlab.config.gitlab.server_fqdn, full_path: bundled_project.full_path, semver: '1.2.0' }
    end

    describe 'GET /ci/catalog/bundled_components' do
      let(:params) { {} }

      def request
        get api('/ci/catalog/bundled_components'), params: params
      end

      it 'lists the components by natural key with their hex digests', :aggregate_failures do
        request

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response).to eq([
          {
            'server_fqdn' => Gitlab.config.gitlab.server_fqdn,
            'full_path' => bundled_project.full_path,
            'semver' => '1.2.0',
            'name' => 'build',
            'file_sha256' => Digest::SHA256.hexdigest('{"format_version":1}')
          },
          {
            'server_fqdn' => Gitlab.config.gitlab.server_fqdn,
            'full_path' => bundled_project.full_path,
            'semver' => '1.2.0',
            'name' => 'test',
            'file_sha256' => Digest::SHA256.hexdigest('test')
          }
        ])
      end

      context 'when a page holds one component' do
        let(:params) { { per_page: 1 } }

        it 'returns the next page through the cursor', :aggregate_failures do
          request

          expect(json_response.pluck('name')).to eq(['build'])
          expect(response.headers['X-Next-Cursor']).to be_present

          get api('/ci/catalog/bundled_components'),
            params: { per_page: 1, cursor: response.headers['X-Next-Cursor'] }

          expect(json_response.pluck('name')).to eq(['test'])
        end
      end

      context 'when descending order is requested' do
        let(:params) { { sort: 'desc' } }

        it 'returns bad request' do
          request

          expect(response).to have_gitlab_http_status(:bad_request)
        end
      end

      it_behaves_like 'rate limited endpoint', rate_limit_key: :ci_catalog_bundled_component_list,
        use_second_scope: false do
        let(:current_user) { nil }
      end
    end

    describe 'GET /ci/catalog/bundled_components/version' do
      let(:params) { natural_key }

      def request
        get api('/ci/catalog/bundled_components/version'), params: params
      end

      it 'returns the version metadata and readme', :aggregate_failures do
        request

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response).to eq(
          'server_fqdn' => Gitlab.config.gitlab.server_fqdn,
          'full_path' => bundled_project.full_path,
          'name' => 'Bundled',
          'description' => 'Bundled components',
          'semver' => '1.2.0',
          'released_at' => '2026-11-18T12:00:00.000Z',
          'readme' => '# Bundled'
        )
      end

      context 'when the version does not exist' do
        let(:params) { natural_key.merge(semver: '9.9.9') }

        it 'returns not found' do
          request

          expect(response).to have_gitlab_http_status(:not_found)
        end
      end

      context 'when a parameter is missing' do
        let(:params) { natural_key.except(:semver) }

        it 'returns bad request' do
          request

          expect(response).to have_gitlab_http_status(:bad_request)
        end
      end

      it_behaves_like 'rate limited endpoint', rate_limit_key: :ci_catalog_bundled_component_fetch,
        use_second_scope: false do
        let(:current_user) { nil }
      end
    end

    describe 'GET /ci/catalog/bundled_components/component' do
      let(:params) { natural_key.merge(name: 'build') }

      def request
        get api('/ci/catalog/bundled_components/component'), params: params
      end

      it 'returns the component with its spec and content', :aggregate_failures do
        request

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response).to eq(
          'server_fqdn' => Gitlab.config.gitlab.server_fqdn,
          'full_path' => bundled_project.full_path,
          'semver' => '1.2.0',
          'name' => 'build',
          'file_sha256' => Digest::SHA256.hexdigest('{"format_version":1}'),
          'spec' => { 'inputs' => { 'stage' => { 'default' => 'test' } } },
          'content' => '{"format_version":1}'
        )
      end

      context 'when the component does not exist' do
        let(:params) { natural_key.merge(name: 'missing') }

        it 'returns not found' do
          request

          expect(response).to have_gitlab_http_status(:not_found)
        end
      end

      context 'when the project is no longer public' do
        before do
          bundled_project.update!(visibility_level: Gitlab::VisibilityLevel::PRIVATE)
        end

        it 'returns not found' do
          request

          expect(response).to have_gitlab_http_status(:not_found)
        end
      end

      it_behaves_like 'rate limited endpoint', rate_limit_key: :ci_catalog_bundled_component_fetch,
        use_second_scope: false do
        let(:current_user) { nil }
      end
    end
  end
end
