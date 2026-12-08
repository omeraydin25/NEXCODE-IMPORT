# frozen_string_literal: true

require 'spec_helper'

# Runs every endpoint against every replicable model. The endpoints share the records of each model,
# because the factories of these models are the main cost of this spec.
RSpec.describe API::Admin::DataManagement, :aggregate_failures, :request_store, :geo, :api, feature_category: :geo_replication do # rubocop:disable RSpec/SpecFilePathFormat -- spec split into per-endpoint files under data_management/
  include ApiHelpers
  include EE::GeoHelpers
  include DataManagementHelpers

  let_it_be(:admin) { create(:admin) }
  let_it_be(:node) { create(:geo_node) }

  before do
    stub_container_registry_config(enabled: true)
  end

  where(model_classes: Gitlab::Geo::ModelMapper.available_models)
  with_them do
    # Created on a primary, so models with a separate state table get their state rows.
    let_it_be(:records) do
      RSpec::Mocks.with_temporary_scope do
        stub_current_geo_node(node)
        stub_primary_site
        stub_container_registry_config(enabled: true)

        create_list(factory_name(self.class.params[:model_classes]), 3, :verification_failed)
      end
    end

    # Created off-primary, so models with a separate state table have no state row.
    let_it_be(:record_without_state) do
      RSpec::Mocks.with_temporary_scope do
        stub_container_registry_config(enabled: true)

        create(factory_name(self.class.params[:model_classes])) # rubocop:disable Rails/SaveBang -- factory
      end
    end

    let(:model_name) { Gitlab::Geo::ModelMapper.convert_to_name(model_classes).pluralize }
    let(:api_path) { "/admin/data_management/#{model_name}" }

    context 'for checksum endpoints' do
      before do
        stub_current_geo_node(node)
        stub_primary_site
      end

      describe 'PUT /admin/data_management/:model_name/:record_identifier/checksum' do
        let(:expected_record) { records.first }

        # We stub a successful verification, because default factories might not include verifiable data
        before do
          allow_next_found_instance_of(model_classes.verification_state_table_class) do |instance|
            allow(instance).to receive(:verification_failed?).and_return(false)
          end
        end

        it 'handles all known replicable model names' do
          put api("#{api_path}/#{expected_record.id}/checksum", admin, admin_mode: true)

          expect(response).to have_gitlab_http_status(:ok)
          expect(json_response).to include('record_identifier' => expected_record.id,
            'model_class' => expected_record.class.name)
        end
      end

      describe 'PUT /admin/data_management/:model_name/checksum' do
        let(:ids_list) { records.map { |model| record_identifier(model) } }

        it 'handles parameters appropriately' do
          allow(::Geo::BulkPrimaryVerificationService).to receive(:new).once.and_call_original
          query_params = "identifiers[]=#{ids_list.first}&identifiers[]=#{ids_list.last}&checksum_state=failed"

          put api("#{api_path}/checksum?#{query_params}", admin, admin_mode: true)

          expect(response).to have_gitlab_http_status(:ok)
          expect(::Geo::BulkPrimaryVerificationService).to have_received(:new) do |klass, params|
            expect(klass).to eq(records.first.class.name)
            expect(params).to be_a(Hash)
            expect(params[:checksum_state]).to eq("verification_failed")
            expect(params[:identifiers]).to contain_exactly(records.first.verification_state_object.id,
              records.last.verification_state_object.id)
          end
        end
      end
    end

    describe 'GET /data_management/:model_name' do
      it 'orders results by primary key' do
        get api(api_path, admin, admin_mode: true)

        expect(response).to have_gitlab_http_status(:ok)

        # Extract IDs from response and verify they're in ascending order
        response_ids = json_response.pluck('record_identifier')
        expect(response_ids).to eq(response_ids.sort)
      end
    end

    describe 'GET /admin/data_management/:model_name/:record_identifier' do
      let(:identifier) { record_identifier(record_without_state) }

      it 'handles all known replicable model names' do
        get api("#{api_path}/#{identifier}", admin, admin_mode: true)

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response).to include('record_identifier' => identifier,
          'model_class' => record_without_state.class.name)
      end
    end
  end
end
