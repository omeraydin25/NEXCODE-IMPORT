# frozen_string_literal: true

require 'spec_helper'

RSpec.describe API::Admin::DataManagement, :aggregate_failures, :request_store, :geo, :api, feature_category: :geo_replication do # rubocop:disable RSpec/SpecFilePathFormat -- spec split into per-endpoint files under data_management/
  include ApiHelpers

  let_it_be(:admin) { create(:admin) }
  let_it_be(:user) { create(:user) }

  describe 'GET /admin/data_management/:model_name/:record_identifier' do
    it_behaves_like 'authorizing granular token permissions', :read_admin_data_management do
      let_it_be(:gpat_model) { create(:snippet_repository) }
      let(:boundary_object) { :instance }
      let(:user) { admin }
      let(:request) do
        get api("/admin/data_management/snippet_repositories/#{gpat_model.id}", personal_access_token: pat)
      end
    end

    context 'with valid model name' do
      let(:expected_model) { create(:snippet_repository) }

      context 'with valid integer id' do
        it 'returns matching object data' do
          get api("/admin/data_management/snippet_repositories/#{expected_model.id}", admin, admin_mode: true)

          expect(response).to have_gitlab_http_status(:ok)
          expect(json_response).to include('record_identifier' => expected_model.id,
            'model_class' => expected_model.class.name)
        end
      end

      context 'with links' do
        let_it_be(:project) { create(:project) }

        it 'returns the links of the record' do
          get api("/admin/data_management/projects/#{project.id}", admin, admin_mode: true)

          expect(response).to have_gitlab_http_status(:ok)
          expect(json_response['links']).to include(
            'type' => 'view_model',
            'text' => s_('Geo|View project'),
            'link' => Gitlab::Routing.url_helpers.admin_project_url(project)
          )
        end
      end

      context 'with valid base64 id' do
        let_it_be(:model) { create(:virtual_registries_packages_maven_cache_remote_entry) }
        # We're using this Entry model because it will be the first model with composite PKs supported by Geo.
        # The model isn't Geo-ready yet, so we need to mock its interface in this test to simulate its future
        # implementation.
        let_it_be(:stubbed_class) do
          Class.new(model.class) do
            include Geo::HasReplicator
          end
        end

        let_it_be(:base64_id) do
          pks = model.class.primary_key
          ids = pks.map { |field| model.read_attribute_before_type_cast(field).to_s }
          Base64.urlsafe_encode64(ids.join(' '))
        end

        before do
          # The VirtualRegistries::Packages::Maven::Cache::Remote::Entry model is not in the allowed list.
          # This is why the url matches`uploads` but I force the ModelMapper to return the stubbed class instead.
          allow(Gitlab::Geo::ModelMapper).to receive(:find_from_name).with('upload').and_return(stubbed_class)
        end

        it 'returns matching object data' do
          get api("/admin/data_management/uploads/#{base64_id}", admin, admin_mode: true)

          expect(response).to have_gitlab_http_status(:ok)
          expect(json_response).to include('record_identifier' => base64_id)
        end
      end

      context 'with invalid id' do
        it 'returns 404 when ID does not exist' do
          get api("/admin/data_management/snippet_repositories/#{non_existing_record_id}", admin, admin_mode: true)

          expect(response).to have_gitlab_http_status(:not_found)
        end

        it 'returns 400 when ID is alphanumeric containing valid ID' do
          get api("/admin/data_management/snippet_repositories/rand#{expected_model.id}", admin, admin_mode: true)

          expect(response).to have_gitlab_http_status(:bad_request)
        end
      end

      context 'with invalid base64 id' do
        let(:model) { create(:virtual_registries_packages_maven_cache_remote_entry) }
        let(:base64_id) do
          expected_id = model.class.primary_key.map { |field| model[field.to_sym].to_s }
          Base64.urlsafe_encode64(expected_id.join('-'))
        end

        before do
          # The VirtualRegistries::Packages::Maven::Cache::Remote::Entry model is not in the allowed list.
          # This is why the url matches`uploads` but I force the ModelMapper to return
          # the MavenCacheEntry double instead of the normally expected `Upload`.
          allow(Gitlab::Geo::ModelMapper).to receive(:find_from_name).with('upload').and_return(model.class)
        end

        it 'returns 400 when base64 does not contain spaces' do
          get api("/admin/data_management/uploads/#{base64_id}", admin, admin_mode: true)

          expect(response).to have_gitlab_http_status(:bad_request)
          expect(json_response).to include('message' => '400 Bad request - Invalid composite key format')
        end
      end
    end

    context 'with invalid model names' do
      # Edge cases - invalid inputs
      it 'returns 400 for non-existent model name' do
        get api('/admin/data_management/non_existent_model/1', admin, admin_mode: true)

        expect(response).to have_gitlab_http_status(:bad_request)
      end

      it 'returns 400 for empty model name' do
        get api('/admin/data_management//1', admin, admin_mode: true)

        expect(response).to have_gitlab_http_status(:bad_request)
      end
    end

    context 'when model exists but no records' do
      it 'returns not_found when no records exist' do
        get api("/admin/data_management/uploads/1", admin, admin_mode: true)

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end

    context 'when not authenticated as admin' do
      # Security boundary tests
      it 'denies access for regular users' do
        get api('/admin/data_management/projects/1', user)

        expect(response).to have_gitlab_http_status(:forbidden)
      end

      it 'denies access for unauthenticated requests' do
        get api('/admin/data_management/projects/1')

        expect(response).to have_gitlab_http_status(:unauthorized)
      end

      it 'denies access for admin without admin mode' do
        get api('/admin/data_management/projects/1', admin)

        expect(response).to have_gitlab_http_status(:forbidden)
      end
    end
  end
end
