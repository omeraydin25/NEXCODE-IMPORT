# frozen_string_literal: true

require 'spec_helper'

RSpec.describe API::Admin::DataManagement, :aggregate_failures, :request_store, :geo, :api, feature_category: :geo_replication do # rubocop:disable RSpec/SpecFilePathFormat -- spec split into per-endpoint files under data_management/
  include ApiHelpers
  include EE::GeoHelpers

  let_it_be(:admin) { create(:admin) }
  let_it_be(:user) { create(:user) }

  describe 'PUT /admin/data_management/:model_name/checksum' do
    let_it_be(:node) { create(:geo_node) }
    let_it_be(:api_path) { "/admin/data_management/merge_request_diffs/checksum" }

    before do
      stub_current_geo_node(node)
      stub_primary_site
    end

    it_behaves_like 'authorizing granular token permissions', :update_admin_data_management do
      let(:boundary_object) { :instance }
      let(:user) { admin }
      let(:request) { put api(api_path, personal_access_token: pat) }
    end

    context 'when authenticated as admin' do
      context 'when not on primary site' do
        before do
          allow(Gitlab::Geo).to receive(:primary?).and_return(false)
        end

        it 'returns 400 bad request' do
          put api(api_path, admin, admin_mode: true)

          expect(response).to have_gitlab_http_status(:bad_request)
          expect(json_response['message']).to eq('400 Bad request - Endpoint only available on primary site.')
        end
      end

      context 'with valid model name' do
        it 'returns service result' do
          expect(::Geo::BulkPrimaryVerificationService).to receive(:new)
                                                              .with("MergeRequestDiff", {})
                                                              .and_call_original

          put api(api_path, admin, admin_mode: true)

          expect(response).to have_gitlab_http_status(:ok)
          expect(json_response).to include('status' => 'success')
        end

        it 'handles parameters appropriately' do
          allow(::Geo::BulkPrimaryVerificationService).to receive(:new).and_call_original
          list = create_list(:external_merge_request_diff, 3, :verification_failed)

          put api("#{api_path}?identifiers[]=#{list.first.id}&identifiers[]=#{list.last.id}&checksum_state=failed",
            admin,
            admin_mode: true)

          expect(response).to have_gitlab_http_status(:ok)
          expect(::Geo::BulkPrimaryVerificationService).to have_received(:new) do |*args|
            expect(args.first).to eq('MergeRequestDiff')
            expect(args.second[:checksum_state]).to eq("verification_failed")
            expect(args.second[:identifiers]).to contain_exactly(list.first.verification_state_object.id,
              list.last.verification_state_object.id)
          end
        end

        context 'when the identifiers match no record' do
          let(:missing_id) { MergeRequestDiff.maximum(:id).to_i + 1_000 }

          before do
            create_list(:external_merge_request_diff, 3, :verification_succeeded)
          end

          it 'says so instead of reporting an enqueued batch update' do
            expect(::Geo::BulkPrimaryVerificationService).not_to receive(:new)

            put api("#{api_path}?identifiers[]=#{missing_id}", admin, admin_mode: true)

            expect(response).to have_gitlab_http_status(:ok)
            expect(json_response).to eq(
              'status' => 'success',
              'message' => 'No records matched the given identifiers.'
            )
          end
        end

        context 'when identifiers is given but blank' do
          it 'still means no filter, so the service is asked to update everything' do
            allow(::Geo::BulkPrimaryVerificationService).to receive(:new).and_call_original

            put api("#{api_path}?identifiers[]=", admin, admin_mode: true)

            expect(response).to have_gitlab_http_status(:ok)
            expect(::Geo::BulkPrimaryVerificationService).to have_received(:new) do |*args|
              expect(args.second).not_to have_key(:identifiers)
            end
          end
        end

        context 'when service returns an error' do
          before do
            allow(::Geo::BulkPrimaryVerificationService).to receive_message_chain(:new, :async_execute)
                                                              .and_return(ServiceResponse.error(message: 'Error'))
          end

          it 'returns error message' do
            put api(api_path, admin, admin_mode: true)

            expect(response).to have_gitlab_http_status(:ok)
            expect(json_response).to include('status' => 'error')
          end
        end
      end

      context 'with invalid model names' do
        # Edge cases - invalid inputs
        it 'returns 400 for non-existent model name' do
          put api('/admin/data_management/non_existent_model/checksum', admin, admin_mode: true)

          expect(response).to have_gitlab_http_status(:bad_request)
        end

        it 'returns 404 for empty model name' do
          put api('/admin/data_management/checksum', admin, admin_mode: true)

          expect(response).to have_gitlab_http_status(:not_found)
        end
      end

      context 'with URL encoding' do
        # Edge cases - URL encoded characters
        it 'handles URL encoded model names' do
          put api('/admin/data_management/lfs%5Fobjects/checksum', admin, admin_mode: true)

          expect(response).to have_gitlab_http_status(:ok)
        end

        it 'handles URL encoded special characters' do
          put api('/admin/data_management/lfs%40objects/checksum', admin, admin_mode: true)

          expect(response).to have_gitlab_http_status(:bad_request)
        end
      end
    end

    context 'when not authenticated as admin' do
      # Security boundary tests
      it 'denies access for regular users' do
        put api(api_path, user)

        expect(response).to have_gitlab_http_status(:forbidden)
      end

      it 'denies access for unauthenticated requests' do
        put api(api_path)

        expect(response).to have_gitlab_http_status(:unauthorized)
      end

      it 'denies access for admin without admin mode' do
        put api(api_path, admin)

        expect(response).to have_gitlab_http_status(:forbidden)
      end
    end
  end
end
