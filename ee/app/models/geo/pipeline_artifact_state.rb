# frozen_string_literal: true

module Geo
  class PipelineArtifactState < Ci::ApplicationRecord
    include ::Geo::VerificationStateDefinition
    include ::Ci::Partitionable

    self.table_name = 'p_ci_pipeline_artifact_states'
    self.primary_key = :pipeline_artifact_id

    belongs_to :pipeline_artifact,
      inverse_of: :pipeline_artifact_state,
      class_name: '::Ci::PipelineArtifact',
      foreign_key: [:pipeline_artifact_id, :partition_id],
      primary_key: [:id, :partition_id]

    partitionable partitioned: true
  end
end
