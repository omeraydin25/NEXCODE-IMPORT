# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Geo::BlobUploadService, feature_category: :geo_replication do
  include EE::GeoHelpers

  let_it_be(:primary, freeze: true) { create(:geo_node, :primary) }

  let(:package_file) do
    create(:package_file, :npm).tap do |file|
      checksum = file.class.sha256_hexdigest(file.file.path)
      file.verification_state_object.update!(verification_checksum: checksum)
    end
  end

  subject(:service) do
    described_class.new(replicable_name: 'package_file', replicable_id: package_file.id, decoded_params: {})
  end

  before do
    stub_current_geo_node(primary)
  end

  describe '#initialize' do
    it 'initializes with valid attributes' do
      expect { service }.not_to raise_error
    end
  end

  describe '#execute' do
    it 'works with valid attributes' do
      expect { service.execute }.not_to raise_error
    end

    it 'errors with an invalid attributes' do
      service = described_class.new(
        replicable_name: 'package_file',
        replicable_id: non_existing_record_id,
        decoded_params: {}
      )

      response = service.execute

      expect(response).to include(code: :not_found)
    end

    it 'returns a file with valid attributes' do
      service = described_class.new(
        replicable_name: 'package_file',
        replicable_id: package_file.id,
        decoded_params: { checksum: package_file.verification_checksum }
      )

      response = service.execute

      expect(response).to include(code: :ok)
      expect(response[:file].path).to eq(package_file.file.path)
    end
  end
end
