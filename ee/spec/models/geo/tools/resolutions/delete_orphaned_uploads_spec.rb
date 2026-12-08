# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Geo::Tools::Resolutions::DeleteOrphanedUploads, :geo, feature_category: :geo_replication do
  include ::EE::GeoHelpers

  let(:error_type) { Geo::Errors::ErrorType.find_by(name: 'orphaned_uploads') }
  let(:failed) { Geo::VerificationState::VERIFICATION_STATE_VALUES[:verification_failed] }

  # Only the legacy upload_states row carries the orphan failure, as before partition verification.
  let(:legacy_only) do
    upload = create(:upload, :verification_failed)
    upload.update_column(:model_id, non_existing_record_id)
    failure = Geo::UploadReplicator.new(model_record: upload).model_is_missing_error_message
    Geo::UploadState.find_or_create_by!(upload_id: upload.id)
      .update!(verification_state: failed, verification_failure: failure)
    upload
  end

  let(:project_orphan) { orphaned_upload(Geo::ProjectUpload) }
  let(:group_orphan) { orphaned_upload(Geo::GroupUpload, :namespace_upload) }
  let(:other_failure) { other_failure_upload(Geo::ProjectUpload) }

  subject(:resolution) { described_class.new(error_type) }

  before do
    stub_current_geo_node(create(:geo_node, :primary))
    allow(Geo::UploadReplicator).to receive(:verification_enabled?).and_return(false)
    project_orphan
    group_orphan
    other_failure
  end

  def fail_verification(upload, partition_model, failure)
    partition_model.find(upload.id).verification_state_object.update!(
      verification_state: failed, verification_failure: failure)
    upload
  end

  def orphaned_upload(partition_model, *traits)
    # The failure text comes from the partition replicator, so this fails if the catalog
    # pattern and the emitted message drift apart.
    upload = create(:upload, *traits)
    upload.update_column(:model_id, non_existing_record_id)
    failure = partition_model.find(upload.id).replicator.model_is_missing_error_message
    fail_verification(upload, partition_model, failure)
  end

  def other_failure_upload(partition_model, *traits)
    fail_verification(create(:upload, *traits), partition_model, 'Could not calculate the checksum')
  end

  describe '#affected_count' do
    it 'counts the matches of every partition and ignores other failures' do
      expect(resolution.affected_count).to eq(2)
    end

    it 'counts matches spread across batches' do
      stub_const("#{described_class.superclass}::BATCH_SIZE", 1)

      expect(resolution.affected_count).to eq(2)
    end

    it 'does not read the legacy upload_states table' do
      legacy_only

      expect(resolution.affected_count).to eq(2)
    end
  end

  describe '#sample' do
    it 'describes the matching uploads of every partition' do
      expect(resolution.sample).to contain_exactly(
        "Upload ##{project_orphan.id} (#{project_orphan.path})",
        "Upload ##{group_orphan.id} (#{group_orphan.path})")
    end

    it 'stops at the limit' do
      expect(resolution.sample(limit: 1).size).to eq(1)
    end

    it 'finds matches spread across batches' do
      stub_const("#{described_class.superclass}::BATCH_SIZE", 1)

      expect(resolution.sample).to contain_exactly(
        "Upload ##{project_orphan.id} (#{project_orphan.path})",
        "Upload ##{group_orphan.id} (#{group_orphan.path})")
    end

    it 'stops querying once it has the sample', :aggregate_failures do
      stub_const("#{described_class.superclass}::BATCH_SIZE", 1)
      other_failure_upload(Geo::GroupUpload, :namespace_upload)

      queries = ActiveRecord::QueryRecorder.new { resolution.sample(limit: 1) }.occurrences.keys

      expect(queries).not_to include(a_string_matching(/LIMIT 0\b/))
      expect(queries).not_to include(a_string_including(Geo::ProjectUploadState.table_name))
    end

    it 'applies the failure filter inside each batch' do
      stub_const("#{described_class.superclass}::BATCH_SIZE", 1)

      queries = ActiveRecord::QueryRecorder.new { resolution.sample }.occurrences.keys
      filtered = queries.select { |sql| sql.include?('ILIKE') }

      expect(filtered).not_to be_empty
      expect(filtered).to all(include('."id" >='))
    end
  end

  describe '#apply' do
    it 'deletes the matches of every partition and leaves other failures', :aggregate_failures do
      expect(resolution.apply).to eq(2)

      expect(Upload.where(id: [project_orphan.id, group_orphan.id])).to be_empty
      expect(Upload.exists?(other_failure.id)).to be(true)
    end

    it 'removes the partition state rows of the deleted uploads', :aggregate_failures do
      resolution.apply

      expect(Geo::ProjectUploadState.exists?(project_upload_id: project_orphan.id)).to be(false)
      expect(Geo::GroupUploadState.exists?(group_upload_id: group_orphan.id)).to be(false)
      expect(Geo::ProjectUploadState.exists?(project_upload_id: other_failure.id)).to be(true)
    end

    it 'deletes matches spread across batches' do
      stub_const("#{described_class.superclass}::BATCH_SIZE", 1)
      orphaned_upload(Geo::ProjectUpload)

      expect { resolution.apply }.to change { Upload.count }.by(-3)
      expect(Upload.exists?(other_failure.id)).to be(true)
    end

    it 'respects the limit when a batch holds more matches than remain', :aggregate_failures do
      orphans = [project_orphan, group_orphan,
        orphaned_upload(Geo::ProjectUpload), orphaned_upload(Geo::GroupUpload, :namespace_upload)]

      expect(resolution.apply(limit: 1)).to eq(1)
      expect(Upload.where(id: orphans.map(&:id)).count).to eq(3)
    end

    it 'leaves an upload that only the legacy upload_states row flags' do
      expect { resolution.apply }.not_to change { Upload.exists?(legacy_only.id) }.from(true)
    end
  end

  context 'when the legacy Upload replicator owns verification' do
    before do
      allow(Geo::UploadReplicator).to receive(:verification_enabled?).and_return(true)
    end

    it 'counts only the failures in upload_states, not those in the partition state tables' do
      legacy_only

      expect(resolution.affected_count).to eq(1)
    end

    it 'counts the match when batching the physical partitions one upload at a time' do
      stub_const("#{described_class.superclass}::BATCH_SIZE", 1)
      legacy_only

      expect(resolution.affected_count).to eq(1)
    end

    it 'describes the upload flagged in upload_states' do
      legacy_only

      expect(resolution.sample).to eq(["Upload ##{legacy_only.id} (#{legacy_only.path})"])
    end

    it 'deletes the upload flagged in upload_states and leaves the partition-only failures',
      :aggregate_failures do
      legacy_only

      expect(resolution.apply).to eq(1)

      expect(Upload.exists?(legacy_only.id)).to be(false)
      expect(Upload.where(id: [project_orphan.id, group_orphan.id]).count).to eq(2)
    end
  end

  context 'when the error type has no match pattern' do
    let(:error_type) { instance_double(Geo::Errors::ErrorType, match_pattern: nil) }

    it 'acts on nothing', :aggregate_failures do
      expect(resolution.affected_count).to eq(0)
      expect(resolution.sample).to eq([])
      expect { resolution.apply }.not_to change { Upload.count }
    end
  end
end
