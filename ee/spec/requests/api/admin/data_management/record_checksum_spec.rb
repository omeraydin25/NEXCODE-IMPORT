# frozen_string_literal: true

require 'spec_helper'

RSpec.describe API::Admin::DataManagement, :aggregate_failures, :request_store, :geo, :api, feature_category: :geo_replication do # rubocop:disable RSpec/SpecFilePathFormat -- spec split into per-endpoint files under data_management/
  include ApiHelpers
  include EE::GeoHelpers

  let_it_be(:admin) { create(:admin) }
  let_it_be(:user) { create(:user) }

  describe 'PUT /admin/data_management/:model_name/:record_identifier/checksum' do
    let(:expected_model) { create(:upload, :with_file) }
    let(:api_path) { "/admin/data_management/uploads/#{expected_model.id}/checksum" }
    let_it_be(:node) { create(:geo_node) }

    before do
      stub_current_geo_node(node)
      stub_primary_site
    end

    it_behaves_like 'authorizing granular token permissions', :update_admin_data_management do
      let(:boundary_object) { :instance }
      let(:user) { admin }
      let(:request) { put api(api_path, personal_access_token: pat) }
    end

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

    context 'when user is not authenticated' do
      it 'returns 401 unauthorized' do
        put api(api_path)

        expect(response).to have_gitlab_http_status(:unauthorized)
      end
    end

    context 'when user is not an admin' do
      it 'returns 403 forbidden' do
        put api(api_path, user)

        expect(response).to have_gitlab_http_status(:forbidden)
      end
    end

    context 'with valid model name' do
      context 'with valid id' do
        it 'returns successful message' do
          put api(api_path, admin, admin_mode: true)

          expect(response).to have_gitlab_http_status(:ok)
          expect(json_response).to include('record_identifier' => expected_model.id,
            'model_class' => expected_model.class.name)
        end

        it 'returns the links of the record' do
          put api(api_path, admin, admin_mode: true)

          expect(response).to have_gitlab_http_status(:ok)
          expect(json_response['links']).to contain_exactly(a_hash_including('type' => 'troubleshooting'))
        end

        context 'when model is not replicable' do
          before do
            allow(expected_model.class).to receive(:respond_to?).with(:replicator_class).and_return(false)
          end

          it 'returns 400 bad request' do
            put api(api_path, admin, admin_mode: true)

            expect(response).to have_gitlab_http_status(:bad_request)
            expect(json_response['message']).to include('is not a verifiable model')
          end
        end

        context 'when model is not verifiable' do
          before do
            allow(expected_model.class.replicator_class).to receive(:verification_enabled?).and_return(false)
          end

          it 'returns 400 bad request' do
            put api(api_path, admin, admin_mode: true)

            expect(response).to have_gitlab_http_status(:bad_request)
            expect(json_response['message']).to include('is not a verifiable model')
          end
        end

        context 'when verification fails' do
          # An upload without file won't be able to get successfully checksummed
          let(:expected_model) { create(:upload) }

          it 'returns 400 bad request' do
            put api(api_path, admin, admin_mode: true)

            expect(response).to have_gitlab_http_status(:bad_request)
            expect(json_response['message']).to include("Verifying uploads/#{expected_model.id} failed")
          end
        end
      end
    end
  end
end
