# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Encryption::DbKeyBaseRotation::FileReencryptor, feature_category: :cell do
  include ::EE::GeoHelpers
  include DbKeyBaseHelpers

  let_it_be(:primary_node, freeze: false) { create(:geo_node, :primary) }
  let_it_be(:secondary_node, freeze: false) { create(:geo_node) }
  let_it_be_with_reload(:state) { create(:terraform_state) }
  let_it_be(:pipeline) { create(:ci_pipeline) }

  # Read before any example stubs the keys
  let!(:old_key) { Settings.db_key_base_keys.last }
  let(:new_key) { SecureRandom.hex(64) }

  def reencrypt(table_name, record)
    table = Gitlab::Encryption::DbKeyBaseRotation::FileTable.find(table_name)

    described_class.new(table).reencrypt(table.scope.where(id: record.id))
  end

  def created_events(replicable_name)
    ::Geo::Event.where(event_name: ::Geo::ReplicatorEvents::EVENT_CREATED, replicable_name: replicable_name)
  end

  before do
    stub_current_geo_node(primary_node)
  end

  it 'has only tables whose model Geo replicates and verifies' do
    Gitlab::Encryption::DbKeyBaseRotation::FileTable.tables.each do |table|
      expect(table.model).to include(::Geo::ReplicableModel, ::Geo::VerifiableModel), table.name
    end
  end

  context 'with a Terraform state version' do
    let!(:state_version) do
      create_with_key(old_key) { create(:terraform_state_version, terraform_state: state) }
    end

    it 'publishes a created event for the re-encrypted file, so that secondaries download it again' do
      stub_db_key_base_keys(old_key, new_key)

      expect { reencrypt('terraform_state_versions', state_version) }
        .to change { created_events('terraform_state_version').count }.by(1)
    end

    it 'resets the verification of a verified file, so that the primary checksums it again' do
      state_version.verification_started!
      state_version.verification_succeeded_with_checksum!('old-checksum', 1.minute.from_now)
      stub_db_key_base_keys(old_key, new_key)

      reencrypt('terraform_state_versions', state_version)

      expect(Terraform::StateVersion.find(state_version.id)).to be_verification_pending
    end

    it 'leaves the verification alone on a secondary' do
      state_version.verification_started!
      state_version.verification_succeeded_with_checksum!('old-checksum', 1.minute.from_now)
      stub_current_geo_node(secondary_node)
      stub_db_key_base_keys(old_key, new_key)

      reencrypt('terraform_state_versions', state_version)

      expect(Terraform::StateVersion.find(state_version.id)).to be_verification_succeeded
    end

    it 'reports a failed verification reset and still publishes the event', :aggregate_failures do
      error = StandardError.new('reset failed')
      allow_next_found_instance_of(Terraform::StateVersion) do |version|
        allow(version).to receive(:verification_pending!).and_raise(error)
      end
      allow(::Gitlab::ErrorTracking).to receive(:track_exception)
      stub_db_key_base_keys(old_key, new_key)

      expect { reencrypt('terraform_state_versions', state_version) }
        .to change { created_events('terraform_state_version').count }.by(1)
      expect(::Gitlab::ErrorTracking).to have_received(:track_exception)
        .with(error, table_name: 'terraform_state_versions', record_id: state_version.id)
    end

    it 'publishes nothing for a file on the current key' do
      stub_db_key_base_keys(new_key, old_key)

      expect { reencrypt('terraform_state_versions', state_version) }
        .not_to change { created_events('terraform_state_version').count }
    end
  end

  context 'with a pipeline variables artifact' do
    let!(:artifact) do
      create_with_key(old_key) { create(:ci_pipeline_artifact, :with_pipeline_variables, pipeline: pipeline) }
    end

    it 'publishes a created event after the CI transaction' do
      stub_db_key_base_keys(old_key, new_key)

      expect { reencrypt('ci_pipeline_artifacts', artifact) }
        .to change { created_events('pipeline_artifact').count }.by(1)
    end

    it 'resets the verification of a verified file' do
      artifact.verification_started!
      artifact.verification_succeeded_with_checksum!('old-checksum', 1.minute.from_now)
      stub_db_key_base_keys(old_key, new_key)

      reencrypt('ci_pipeline_artifacts', artifact)

      expect(Ci::PipelineArtifact.find(artifact.id)).to be_verification_pending
    end
  end
end
