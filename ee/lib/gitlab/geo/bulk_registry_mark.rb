# frozen_string_literal: true

module Gitlab
  module Geo
    # Marks object storage registries on a reattached Geo secondary as synced and verified in
    # bulk, from one listing of the bucket, instead of one Geo sync job per file.
    module BulkRegistryMark
      # size_column: the model column that holds the stored object size, when there is one. Pipeline artifacts are
      # encrypted at rest, so their stored object is larger than their size column.
      DATA_TYPES = {
        'job_artifact' => {
          replicator: 'Geo::JobArtifactReplicator', uploader: 'JobArtifactUploader', size_column: :size
        },
        'pipeline_artifact' => {
          replicator: 'Geo::PipelineArtifactReplicator', uploader: 'Ci::PipelineArtifactUploader', size_column: nil
        },
        'merge_request_diff' => {
          replicator: 'Geo::MergeRequestDiffReplicator', uploader: 'ExternalDiffUploader', size_column: nil
        }
      }.freeze
    end
  end
end
