# frozen_string_literal: true

module Geo
  class JobArtifactState < Ci::ApplicationRecord
    include ::Geo::VerificationStateDefinition
    include ::Ci::Partitionable

    self.primary_key = :job_artifact_id

    belongs_to :job_artifact,
      inverse_of: :job_artifact_state,
      class_name: 'Ci::JobArtifact',
      foreign_key: [:job_artifact_id, :partition_id],
      primary_key: [:id, :partition_id]
  end
end
