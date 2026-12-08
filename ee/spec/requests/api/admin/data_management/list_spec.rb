# frozen_string_literal: true

require 'spec_helper'

RSpec.describe API::Admin::DataManagement, :aggregate_failures, :request_store, :geo, :api, feature_category: :geo_replication do # rubocop:disable RSpec/SpecFilePathFormat -- spec split into per-endpoint files under data_management/
  include ApiHelpers
  include EE::GeoHelpers
  include DataManagementHelpers

  let_it_be(:admin) { create(:admin) }
  let_it_be(:user) { create(:user) }

  describe 'GET /data_management/:model_name' do
    it_behaves_like 'authorizing granular token permissions', :read_admin_data_management do
      let(:boundary_object) { :instance }
      let(:user) { admin }
      let(:request) { get api("/admin/data_management/snippet_repositories", personal_access_token: pat) }
    end

    context 'when authenticated as admin' do
      context 'with valid model name' do
        let(:api_path) { "/admin/data_management/snippet_repositories" }

        it 'returns matching object data' do
          expected_model = create(:snippet_repository)

          get api(api_path, admin, admin_mode: true)

          expect(response).to have_gitlab_http_status(:ok)
          expect(json_response.first).to include('record_identifier' => record_identifier(expected_model),
            'model_class' => expected_model.class.name)
        end

        it 'does not return links' do
          create(:snippet_repository)

          get api(api_path, admin, admin_mode: true)

          expect(response).to have_gitlab_http_status(:ok)
          expect(json_response.first).not_to have_key('links')
        end

        context 'with pagination and ordering' do
          it 'paginates results correctly' do
            create_list(:snippet_repository, 6)

            get api("#{api_path}?per_page=5", admin, admin_mode: true)

            expect(response).to have_gitlab_http_status(:ok)
            expect(json_response.size).to eq(5)
            expect(response.headers['X-Next-Page']).to eq('2')
            expect(response.headers['X-Page']).to eq('1')
            expect(response.headers['X-Per-Page']).to eq('5')

            get api("#{api_path}?per_page=5&page=2", admin, admin_mode: true)

            expect(response).to have_gitlab_http_status(:ok)
            expect(json_response.size).to eq(1) # Remaining 1 record
            expect(response.headers['X-Page']).to eq('2')
            expect(response.headers['X-Next-Page']).to be_empty
          end

          it 'handles pagination with ordering correctly' do
            create_list(:ee_ci_job_artifact, 4)

            get api("/admin/data_management/ci_job_artifacts?per_page=3", admin, admin_mode: true)
            first_page_ids = json_response.pluck('record_identifier')

            get api("/admin/data_management/ci_job_artifacts?per_page=3&page=2", admin, admin_mode: true)
            second_page_ids = json_response.pluck('record_identifier')

            # Verify ordering is maintained across pages
            expect(first_page_ids).to eq(first_page_ids.sort)
            expect(second_page_ids).to eq(second_page_ids.sort)
            expect(first_page_ids.last).to be < second_page_ids.first
          end
        end

        context 'with keyset pagination and ordering' do
          let_it_be(:list) { create_list(:snippet_repository, 3) }

          it 'returns first page with cursor to next page' do
            get api(api_path, admin, admin_mode: true), params: { pagination: 'keyset', per_page: 2 }

            expect(response).to have_gitlab_http_status(:ok)
            expect(json_response.size).to eq(2)
            expect(json_response.pluck('record_identifier')).to contain_exactly(list.first.id, list.second.id)
            expect(response.headers["Link"]).to include("cursor")
            next_cursor = response.headers["Link"].match("(?<cursor_data>cursor=.*?)&")["cursor_data"]

            get api(api_path, admin, admin_mode: true),
              params: { pagination: 'keyset', per_page: 2 }.merge(Rack::Utils.parse_query(next_cursor))

            expect(json_response.size).to eq(1)
            expect(json_response.pluck('record_identifier')).to contain_exactly(list.last.id)
            expect(response.headers).not_to include("Link")
          end

          it 'orders descending results correctly' do
            get api(api_path, admin, admin_mode: true), params: { pagination: 'keyset', per_page: 3, sort: 'desc' }

            expect(response).to have_gitlab_http_status(:ok)
            expect(json_response.size).to eq(3)
            expect(json_response.pluck('record_identifier')).to eq(list.map(&:id).reverse)
          end

          it 'orders ascending results correctly' do
            get api(api_path, admin, admin_mode: true), params: { pagination: 'keyset', per_page: 3, sort: 'asc' }

            expect(response).to have_gitlab_http_status(:ok)
            expect(json_response.size).to eq(3)
            expect(json_response.pluck('record_identifier')).to eq(list.map(&:id))
          end
        end

        context 'with composite ids' do
          let_it_be(:list) { create_list(:virtual_registries_packages_maven_cache_remote_entry, 6) }
          let_it_be(:ids_list) { list.map { |model| record_identifier(model) } }
          # We're using this Entry model because it will be the first model with composite PKs supported by Geo.
          # The model isn't Geo-ready yet, so we need to mock its interface in this test to simulate its future
          # implementation.
          let_it_be(:orderable_klass) do
            Class.new(list.first.class) do
              include Orderable
            end
          end

          before do
            # The VirtualRegistries::Packages::Maven::Cache::Remote::Entry model is not in the allowed list yet.
            # This is why we need to force the ModelMapper to return the stubbed class instead of the model
            # passed as parameters.
            allow(Gitlab::Geo::ModelMapper).to receive(:find_from_name)
                                                  .with('snippet_repository')
                                                  .and_return(orderable_klass)
          end

          it 'filters passed ids' do
            get api("#{api_path}?identifiers[]=#{ids_list.first}&identifiers[]=#{ids_list.last}",
              admin,
              admin_mode: true)

            expect(response).to have_gitlab_http_status(:ok)
            expect(json_response.pluck('record_identifier')).to match_array([ids_list.first, ids_list.last])
            expect(json_response.size).to eq(2)
          end

          context 'with offset pagination' do
            it 'paginates results' do
              get api("#{api_path}?per_page=5", admin, admin_mode: true)

              expect(response).to have_gitlab_http_status(:ok)
              expect(json_response.size).to eq(5)
              expect(response.headers['X-Next-Page']).to eq('2')
              expect(response.headers['X-Page']).to eq('1')
              expect(response.headers['X-Per-Page']).to eq('5')

              get api("#{api_path}?per_page=5&page=2", admin, admin_mode: true)

              expect(response).to have_gitlab_http_status(:ok)
              expect(json_response.size).to eq(1) # Remaining 1 record
              expect(response.headers['X-Page']).to eq('2')
              expect(response.headers['X-Next-Page']).to be_empty
            end
          end

          context 'with keyset pagination and ordering' do
            it 'returns first page with cursor to next page' do
              get api(api_path, admin, admin_mode: true), params: { pagination: 'keyset', per_page: 5 }

              expect(response).to have_gitlab_http_status(:ok)
              expect(json_response.size).to eq(5)

              expect(json_response.pluck('record_identifier')).to match_array(ids_list.first(5))
              expect(response.headers["Link"]).to include("cursor")
              next_cursor = response.headers["Link"].match("(?<cursor_data>cursor=.*?)&")["cursor_data"]

              get api(api_path, admin, admin_mode: true),
                params: { pagination: 'keyset', per_page: 5 }.merge(Rack::Utils.parse_query(next_cursor))

              expect(json_response.size).to eq(1)
              expect(json_response.pluck('record_identifier')).to match_array(ids_list.last(1))
              expect(response.headers).not_to include("Link")
            end

            it 'orders descending results correctly' do
              get api(api_path, admin, admin_mode: true), params: { pagination: 'keyset', per_page: 6, sort: 'desc' }

              expect(response).to have_gitlab_http_status(:ok)
              expect(json_response.size).to eq(6)
              expect(json_response.pluck('record_identifier')).to eq(ids_list.reverse)
            end

            it 'orders ascending results correctly' do
              get api(api_path, admin, admin_mode: true), params: { pagination: 'keyset', per_page: 6, sort: 'asc' }

              expect(response).to have_gitlab_http_status(:ok)
              expect(json_response.size).to eq(6)
              expect(json_response.pluck('record_identifier')).to eq(ids_list)
            end
          end
        end

        context 'with filtering based on ids' do
          context 'with integer ids' do
            let(:list) { create_list(:project_wiki_repository, 3) }
            let(:path) { "/admin/data_management/projects_wiki_repositories" }

            it 'filters passed ids' do
              get api("#{path}?identifiers[]=#{list.first.id}&identifiers[]=#{list.last.id}",
                admin,
                admin_mode: true)

              expect(response).to have_gitlab_http_status(:ok)
              expect(json_response.pluck('record_identifier')).to match_array([list.first.id, list.last.id])
              expect(json_response.size).to eq(2)
            end
          end

          context 'with invalid ids' do
            it 'returns 400 with mixed ids' do
              fake_b64 = Base64.urlsafe_encode64('1 2 3')

              get api("/admin/data_management/uploads?identifiers[]=1&identifiers[]=#{fake_b64}",
                admin,
                admin_mode: true)

              expect(response).to have_gitlab_http_status(:bad_request)
              expect(json_response['message']).to include('invalid base64')
            end

            it 'returns 400 with invalid composite keys' do
              fake_ids = [Base64.urlsafe_encode64('1 2 3'), Base64.urlsafe_encode64('4-5-6')]
              url = "/admin/data_management/uploads?identifiers[]=#{fake_ids.first}&identifiers[]=#{fake_ids.last}"

              get api(url, admin, admin_mode: true)

              expect(response).to have_gitlab_http_status(:bad_request)
              expect(json_response['message']).to include('Invalid composite key format')
            end

            it 'does not filter with empty ids' do
              list = create_list(:external_merge_request_diff, 3)

              get api("/admin/data_management/merge_request_diffs?identifiers[]=", admin, admin_mode: true)

              expect(response).to have_gitlab_http_status(:ok)
              expect(json_response.pluck('record_identifier')).to match_array(list.map(&:id))
              expect(json_response.size).to eq(3)
            end
          end
        end

        context 'with filtering based on status' do
          context 'with valid status' do
            let_it_be(:node) { create(:geo_node) }
            let(:succeeded_record) { build(:upload, :verification_succeeded) }
            let(:failed_record) { build(:upload, :verification_failed) }
            let(:pending_record) { build_record_for_given_state(:verification_pending) }
            let(:started_record) { build_record_for_given_state(:verification_started) }
            let(:disabled_record) { build_record_for_given_state(:verification_disabled) }

            def build_record_for_given_state(state)
              build(:upload, verification_state: Upload.verification_state_value(state))
            end

            before do
              stub_current_geo_node(node)
              stub_primary_site

              succeeded_record.save!
              failed_record.save!
              pending_record.save!
              started_record.save!
              disabled_record.save!
            end

            where(status: %w[pending started succeeded failed disabled])
            with_them do
              it 'returns matching object data' do
                get api("/admin/data_management/uploads?checksum_state=#{status}", admin, admin_mode: true)

                expect(response).to have_gitlab_http_status(:ok)
                expect(json_response.first).to include('record_identifier' => send(:"#{status}_record").id)
                expect(json_response.size).to eq(1)
              end
            end
          end

          context 'with invalid status' do
            it 'returns 400' do
              get api('/admin/data_management/projects?checksum_state=invalid', admin, admin_mode: true)

              expect(response).to have_gitlab_http_status(:bad_request)
            end
          end

          context 'for Packages::Nuget::Symbol' do
            let_it_be(:node) { create(:geo_node) }
            let_it_be(:succeeded_record) { create(:nuget_symbol, :verification_succeeded) }
            let_it_be(:failed_record) { create(:nuget_symbol, :verification_failed) }

            before do
              stub_current_geo_node(node)
              stub_primary_site
            end

            it 'returns matching object data' do
              get api('/admin/data_management/packages_nuget_symbols?checksum_state=succeeded', admin,
                admin_mode: true)

              expect(response).to have_gitlab_http_status(:ok)
              expect(json_response.first).to include('record_identifier' => succeeded_record.id)
              expect(json_response.size).to eq(1)
            end
          end
        end
      end

      context 'with case variations' do
        it 'returns 400 for uppercase model names' do
          get api('/admin/data_management/LFS_OBJECTS', admin, admin_mode: true)

          expect(response).to have_gitlab_http_status(:bad_request)
        end

        it 'returns 400 for mixed case model names' do
          get api('/admin/data_management/Lfs_Objects', admin, admin_mode: true)

          expect(response).to have_gitlab_http_status(:bad_request)
        end
      end

      context 'with invalid model names' do
        # Edge cases - invalid inputs
        it 'returns 400 for non-existent model name' do
          get api('/admin/data_management/non_existent_model', admin, admin_mode: true)

          expect(response).to have_gitlab_http_status(:bad_request)
        end

        it 'returns 404 for empty model name' do
          get api('/admin/data_management/', admin, admin_mode: true)

          expect(response).to have_gitlab_http_status(:not_found)
        end
      end

      context 'with boundary length inputs' do
        # Boundary cases - very long strings
        it 'handles very long model names gracefully' do
          long_model_name = 'a' * 1000
          get api("/admin/data_management/#{long_model_name}", admin, admin_mode: true)

          expect(response).to have_gitlab_http_status(:bad_request)
        end

        it 'handles single character model name' do
          get api('/admin/data_management/a', admin, admin_mode: true)

          expect(response).to have_gitlab_http_status(:bad_request)
        end
      end

      context 'with URL encoding' do
        # Edge cases - URL encoded characters
        it 'handles URL encoded model names' do
          get api('/admin/data_management/lfs%5Fobjects', admin, admin_mode: true)

          expect(response).to have_gitlab_http_status(:ok)
        end

        it 'handles URL encoded special characters' do
          get api('/admin/data_management/lfs%40object', admin, admin_mode: true)

          expect(response).to have_gitlab_http_status(:bad_request)
        end
      end

      context 'when model exists but no records' do
        it 'returns the model class even when no records exist' do
          get api("/admin/data_management/uploads", admin, admin_mode: true)

          expect(response).to have_gitlab_http_status(:ok)
          expect(json_response).to eq([])
        end
      end
    end

    context 'when not authenticated as admin' do
      # Security boundary tests
      it 'denies access for regular users' do
        get api('/admin/data_management/lfs_objects', user)

        expect(response).to have_gitlab_http_status(:forbidden)
      end

      it 'denies access for unauthenticated requests' do
        get api('/admin/data_management/lfs_objects')

        expect(response).to have_gitlab_http_status(:unauthorized)
      end

      it 'denies access for admin without admin mode' do
        get api('/admin/data_management/lfs_objects', admin)

        expect(response).to have_gitlab_http_status(:forbidden)
      end
    end

    context 'when ModelMapper raises exceptions' do
      # Edge cases - error handling
      it 'handles ModelMapper exceptions gracefully' do
        allow(Gitlab::Geo::ModelMapper).to receive(:find_from_name)
                                              .and_raise(StandardError)

        get api('/admin/data_management/lfs_objects', admin, admin_mode: true)

        expect(response).to have_gitlab_http_status(:internal_server_error)
      end

      it 'handles nil return from ModelMapper' do
        allow(Gitlab::Geo::ModelMapper).to receive(:find_from_name)
                                              .and_return(nil)

        get api('/admin/data_management/lfs_objects', admin, admin_mode: true)

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end
  end
end
