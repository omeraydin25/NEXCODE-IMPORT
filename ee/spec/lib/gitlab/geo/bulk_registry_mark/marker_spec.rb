# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Geo::BulkRegistryMark::Marker, :geo, feature_category: :geo_replication do
  include EE::GeoHelpers

  let_it_be(:primary) { create(:geo_node, :primary) }
  let(:secondary) { create(:geo_node, :secondary, sync_object_storage: true) }
  let(:cutoff) { 1.hour.from_now }
  let(:write) { true }
  let(:match_all_rows) { false }
  let(:marker) do
    described_class.new(data_type: 'job_artifact', cutoff: cutoff, write: write, match_all_rows: match_all_rows)
  end

  let(:artifact) { create(:ci_job_artifact, :archive, :remote_store) }
  let(:registry) { create(:geo_job_artifact_registry, job_artifact: artifact) }
  let(:replicator) { Geo::JobArtifactReplicator.new(model_record: artifact) }
  let(:key) { replicator.registry_blob_location[:blob_path] }
  let(:checksum) { replicator.format_file_size_for_checksum(artifact.size.to_s) }
  let(:listing) { { key => artifact.size } }

  before do
    stub_current_geo_node(secondary)
    stub_artifacts_object_storage
    registry
    set_primary_state(verified: true, checksum: checksum)
  end

  def set_primary_state(verified:, checksum:)
    set_state(artifact, verified: verified, checksum: checksum)
  end

  def set_state(record, verified:, checksum:)
    model = record.class
    key = model.verification_state_model_key
    state = model.verification_state_table_class.find_or_initialize_by(key => record.id)
    state.public_send(:"#{key.to_s.delete_suffix('_id')}=", record)
    # As on a primary: the state table has no sha_attribute, so the checksum string is stored as is
    state.verification_checksum = checksum
    state.verification_state = model.verification_state_value(
      verified ? :verification_succeeded : :verification_pending
    )
    state.save!
  end

  def mark
    marker.mark([artifact.id], listing)
  end

  it 'marks a matching brand new row as synced and verified' do
    freeze_time do
      expect(mark).to include(candidate_rows: 1, matched: 1, updated: 1, reset_after_recheck: 0)

      expected = Geo::JobArtifactRegistry
        .synced_and_verified_attributes(verification_checksum: checksum, time: Time.current)
      expect(registry.reload).to have_attributes(expected.merge(blob_path: key))
    end
  end

  it 'does not write without write' do
    marker = described_class.new(data_type: 'job_artifact', cutoff: cutoff)

    expect(marker.mark([artifact.id], listing)).to include(matched: 1, updated: 0)
    expect(registry.reload).to be_pending
  end

  it 'leaves a record that does not belong on this secondary' do
    secondary.update!(sync_object_storage: false)

    expect(mark).to include(candidate_rows: 1, not_found_or_after_cutoff: 1, matched: 0, updated: 0)
    expect(registry.reload).to be_pending
  end

  it 'leaves a row that is not brand new' do
    registry.update!(retry_count: 1)

    expect(mark).to include(planned_ids: 1, not_eligible: 1, no_registry_row: 0, candidate_rows: 0, updated: 0)
  end

  it 'counts a planned id that has no registry row yet' do
    other = create(:ci_job_artifact, :archive, :remote_store)

    expect(marker.mark([artifact.id, other.id], listing))
      .to include(planned_ids: 2, no_registry_row: 1, not_eligible: 0, candidate_rows: 1, updated: 1)
  end

  it 'leaves a started row, which may be a download in progress' do
    registry.update!(state: Geo::JobArtifactRegistry.state_value(:started))

    expect(mark).to include(candidate_rows: 0, updated: 0)
  end

  it 'leaves a record created after the cutoff' do
    marker = described_class.new(data_type: 'job_artifact', cutoff: artifact.created_at, write: true)

    expect(marker.mark([artifact.id], listing)).to include(not_found_or_after_cutoff: 1, updated: 0)
  end

  it 'leaves a file in local storage' do
    artifact.update_column(:file_store, ObjectStorage::Store::LOCAL)

    expect(mark).to include(not_in_object_storage: 1, updated: 0)
  end

  it 'leaves a record without a usable blob path' do
    allow_next_instance_of(Geo::JobArtifactReplicator) do |instance|
      allow(instance).to receive(:registry_blob_location).and_return({ blob_path: nil, uploader_class: nil })
    end

    expect(mark).to include(no_blob_path: 1, updated: 0)
  end

  it 'leaves a file that is not in the listing' do
    expect(marker.mark([artifact.id], {})).to include(not_listed: 1, updated: 0)
  end

  it 'leaves a job artifact whose size column differs from the listed size' do
    expect(marker.mark([artifact.id], { key => artifact.size + 1 })).to include(size_differs: 1, updated: 0)
  end

  it 'leaves a record the primary has not verified' do
    set_primary_state(verified: false, checksum: checksum)

    expect(mark).to include(primary_not_verified: 1, updated: 0)
  end

  it 'leaves a record that has no primary state row' do
    Geo::JobArtifactState.where(job_artifact_id: artifact.id).delete_all

    expect(mark).to include(primary_not_verified: 1, updated: 0)
  end

  it 'leaves a record whose primary state has no checksum yet' do
    set_primary_state(verified: false, checksum: nil)

    expect(mark).to include(primary_not_verified: 1, updated: 0)
    expect(registry.reload).to be_pending
  end

  it 'leaves a record whose primary checksum differs from the listed size' do
    set_primary_state(verified: true, checksum: 'beef')

    expect(mark).to include(checksum_differs: 1, updated: 0)
  end

  it 'only updates rows that are still pending and brand new at write time' do
    allow(marker).to receive(:matching_rows).and_wrap_original do |original, *args|
      original.call(*args).tap { registry.update_column(:retry_count, 1) }
    end

    expect(mark).to include(matched: 1, updated: 0)
    expect(registry.reload.retry_count).to eq(1)
  end

  it 'resyncs a written row whose primary state changed before the write' do
    allow(marker).to receive(:matching_rows).and_wrap_original do |original, *args|
      original.call(*args).tap { set_primary_state(verified: true, checksum: 'beef') }
    end

    expect(mark).to include(updated: 1, reset_after_recheck: 1)
    expect(registry.reload).to be_pending
    expect(registry).not_to be_verification_succeeded
  end

  it 'raises when a written row whose primary state changed cannot be reset' do
    allow(marker).to receive(:matching_rows).and_wrap_original do |original, *args|
      original.call(*args).tap { set_primary_state(verified: true, checksum: 'beef') }
    end
    allow_next_found_instance_of(Geo::JobArtifactRegistry) do |instance|
      allow(instance).to receive(:resync).and_return(false)
    end

    expect { mark }.to raise_error(described_class::Error, /Could not reset registries #{registry.id}/)
  end

  it 'reads the primary checksum as the string the primary stored' do
    raw = Geo::JobArtifactState.connection.select_value(
      "SELECT encode(verification_checksum, 'hex') FROM ci_job_artifact_states WHERE job_artifact_id = #{artifact.id}"
    )

    expect(raw).to eq(checksum.unpack1('H*'))
    expect(mark).to include(matched: 1, updated: 1)
  end

  it 'compares an odd length size with the zero padded checksum the primary records' do
    artifact.update_column(:size, 123)
    set_primary_state(verified: true, checksum: '0123')

    expect(marker.mark([artifact.id], { key => 123 })).to include(matched: 1, updated: 1)
    expect(registry.reload.verification_checksum).to eq('0123')
  end

  context 'with match_all_rows' do
    let(:write) { false }
    let(:match_all_rows) { true }

    it 'evaluates rows that are not brand new' do
      registry.update!(retry_count: 1)

      expect(mark).to include(candidate_rows: 1, matched: 1, updated: 0)
    end

    it 'counts a planned id without a registry row as missing' do
      other = create(:ci_job_artifact, :archive, :remote_store)

      expect(marker.mark([artifact.id, other.id], listing))
        .to include(planned_ids: 2, no_registry_row: 1, not_eligible: 0, candidate_rows: 1)
    end
  end

  it 'refuses match_all_rows with write' do
    expect { described_class.new(data_type: 'job_artifact', cutoff: cutoff, write: true, match_all_rows: true) }
      .to raise_error(ArgumentError, /read-only/)
  end

  it 'sums the counters over calls' do
    marker.mark([artifact.id], {})
    marker.mark([artifact.id], {})

    expect(marker.counters).to include(candidate_rows: 2, not_listed: 2)
  end

  it 'marks several matching rows in one write and leaves every other row' do
    other = create(:ci_job_artifact, :archive, :remote_store)
    other.update_column(:size, artifact.size + 7)
    other_registry = create(:geo_job_artifact_registry, job_artifact: other)
    other_replicator = Geo::JobArtifactReplicator.new(model_record: other)
    other_key = other_replicator.registry_blob_location[:blob_path]
    other_checksum = other_replicator.format_file_size_for_checksum(other.size.to_s)
    set_state(other, verified: true, checksum: other_checksum)
    listing[other_key] = other.size

    unlisted = create(:ci_job_artifact, :archive, :remote_store)
    unlisted_registry = create(:geo_job_artifact_registry, job_artifact: unlisted)
    not_planned_registry = create(:geo_job_artifact_registry,
      job_artifact: create(:ci_job_artifact, :archive, :remote_store))

    expect(marker.mark([artifact.id, other.id, unlisted.id], listing))
      .to include(candidate_rows: 3, matched: 2, updated: 2, not_listed: 1)
    expect(registry.reload).to have_attributes(verification_checksum: checksum, blob_path: key)
    expect(other_registry.reload).to have_attributes(verification_checksum: other_checksum, blob_path: other_key)
    expect(unlisted_registry.reload).to be_pending
    expect(not_planned_registry.reload).to be_pending
  end

  it 'locks the rows it checks in the UPDATE, so a row a sync worker started meanwhile is left out' do
    recorder = ActiveRecord::QueryRecorder.new { mark }

    expect(recorder.log).to include(a_string_matching(/\A\s*UPDATE .*FOR UPDATE/m))
  end

  it 'resyncs a written row whose primary state row was removed before the recheck' do
    allow(marker).to receive(:matching_rows).and_wrap_original do |original, *args|
      original.call(*args).tap { Geo::JobArtifactState.where(job_artifact_id: artifact.id).delete_all }
    end

    expect(mark).to include(updated: 1, reset_after_recheck: 1)
    expect(registry.reload).to be_pending
  end

  shared_examples 'a data type without a size column' do |data_type|
    let(:marker) { described_class.new(data_type: data_type, cutoff: cutoff, write: true) }
    let(:replicator) { record.replicator }
    let(:key) { replicator.registry_blob_location[:blob_path] }
    let(:size) { 1234 }
    let(:checksum) { replicator.format_file_size_for_checksum(size.to_s) }

    before do
      set_state(record, verified: true, checksum: checksum)
    end

    it 'marks a matching brand new row and stores its blob path' do
      expect(marker.mark([record.id], { key => size })).to include(candidate_rows: 1, matched: 1, updated: 1)
      expect(record_registry.reload).to have_attributes(
        verification_checksum: checksum, blob_path: key
      )
      expect(record_registry).to be_synced
      expect(record_registry).to be_verification_succeeded
    end

    it 'leaves a row whose primary checksum differs from the listed size' do
      expect(marker.mark([record.id], { key => size + 1 })).to include(checksum_differs: 1, updated: 0)
      expect(record_registry.reload).to be_pending
    end
  end

  context 'with pipeline artifacts' do
    let(:record) { create(:ci_pipeline_artifact, :remote_store) }
    let(:record_registry) { create(:geo_pipeline_artifact_registry, pipeline_artifact: record) }

    before do
      allow(Ci::PipelineArtifactUploader).to receive(:object_store_options)
        .and_return(JobArtifactUploader.object_store_options)
      record_registry
    end

    it_behaves_like 'a data type without a size column', 'pipeline_artifact'
  end

  context 'with merge request diffs' do
    let(:record) { create(:external_merge_request_diff) }
    let(:record_registry) { create(:geo_merge_request_diff_registry, merge_request_diff: record) }

    before do
      stub_external_diffs_object_storage(ExternalDiffUploader)
      record.update_column(:external_diff_store, ObjectStorage::Store::REMOTE)
      record_registry
    end

    it_behaves_like 'a data type without a size column', 'merge_request_diff'

    it 'counts a planned diff stored in the database as not replicable' do
      marker = described_class.new(data_type: 'merge_request_diff', cutoff: cutoff)
      in_database = create(:merge_request).merge_request_diff
      in_database.update_column(:stored_externally, false)

      expect(marker.mark([in_database.id], {}))
        .to include(planned_ids: 1, not_replicable: 1, no_registry_row: 0, not_eligible: 0)
    end
  end
end
