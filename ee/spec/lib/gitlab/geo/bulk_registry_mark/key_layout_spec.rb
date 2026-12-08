# frozen_string_literal: true

require 'spec_helper'

# The planner builds listing prefixes from key layouts it knows, and the marker looks each record up by the key its
# uploader stores. This checks the two agree, so a layout change cannot turn every row into `not_listed` unnoticed.
RSpec.describe 'Geo bulk registry mark key layout', :geo, feature_category: :geo_replication do
  let_it_be(:project) { create(:project) }
  let(:job_artifact) { create(:ci_job_artifact, :archive, :remote_store, job: create(:ci_build, project: project)) }
  let(:pipeline_artifact) do
    create(:ci_pipeline_artifact, :remote_store, pipeline: create(:ci_pipeline, project: project))
  end

  let(:merge_request_diff) { create(:external_merge_request_diff) }
  let(:planner) do
    Gitlab::Geo::BulkRegistryMark::Planner.new(
      data_types: Gitlab::Geo::BulkRegistryMark::DATA_TYPES.keys, shard_index: 0, shard_count: 1
    )
  end

  before do
    stub_artifacts_object_storage
    stub_artifacts_object_storage(Ci::PipelineArtifactUploader)
    stub_external_diffs_object_storage(ExternalDiffUploader)
  end

  def listed?(unit, key)
    key.start_with?(unit.prefix) &&
      unit.skip_prefixes.to_a.none? { |skip| key.start_with?(skip) } &&
      (unit.start_after.nil? || key > unit.start_after) &&
      (unit.stop_before.nil? || key < unit.stop_before)
  end

  shared_examples 'planned in a unit whose listing holds the record key' do
    it 'plans every record in a unit that lists its key' do
      merge_request_diff.external_diff.migrate!(ObjectStorage::Store::REMOTE)
      records = {
        'job_artifact' => job_artifact, 'pipeline_artifact' => pipeline_artifact,
        'merge_request_diff' => merge_request_diff
      }
      units = planner.each_unit.to_a

      records.each do |data_type, record|
        key = record.replicator.registry_blob_location[:blob_path]
        unit = units.find { |u| u.model_ids.fetch(data_type, []).include?(record.id) }

        expect(unit).to be_present, "#{data_type} was not planned"
        expect(listed?(unit, key)).to be(true),
          "#{data_type} key #{key} is outside unit #{unit.to_h.except(:model_ids)}"
      end
    end
  end

  it_behaves_like 'planned in a unit whose listing holds the record key'

  context 'with a project planned on its own' do
    let(:final_artifact) { create(:ci_job_artifact, :archive, :remote_store, job: create(:ci_build, project: project)) }

    before do
      stub_const('Gitlab::Geo::BulkRegistryMark::Planner::LARGE_PROJECT_ARTIFACTS', 0)
      hash = Digest::SHA2.hexdigest(project.id.to_s)
      final_artifact.update_column(:file_final_path, "#{hash[0, 2]}/#{hash[2, 2]}/#{hash}/@final/ab/cd/rest")
    end

    it_behaves_like 'planned in a unit whose listing holds the record key'

    it 'plans a direct upload final path in a unit that lists its key' do
      record = Ci::JobArtifact.find(final_artifact.id)
      key = record.replicator.registry_blob_location[:blob_path]
      unit = planner.each_unit.find { |u| u.model_ids.fetch('job_artifact', []).include?(record.id) }

      expect(key).to include('/@final/')
      expect(listed?(unit, key)).to be(true)
    end
  end

  context 'with a bucket prefix' do
    before do
      [JobArtifactUploader, Ci::PipelineArtifactUploader, ExternalDiffUploader].each do |uploader|
        allow(uploader.object_store_options).to receive(:bucket_prefix).and_return('tenant/prefix')
      end
    end

    it_behaves_like 'planned in a unit whose listing holds the record key'

    it 'uses keys under the bucket prefix' do
      expect(job_artifact.replicator.registry_blob_location[:blob_path]).to start_with('tenant/prefix/')
    end
  end
end
