# frozen_string_literal: true

module Mutations
  module Ci
    module JobArtifact
      class Destroy < BaseMutation
        graphql_name 'ArtifactDestroy'

        authorize :delete_job_artifact
        authorize_granular_token permissions: :delete_job_artifact, boundary_argument: :id, boundary: :project,
          boundary_type: :project

        ArtifactID = ::Types::GlobalIDType[::Ci::JobArtifact]

        argument :id,
          ArtifactID,
          required: true,
          description: 'ID of the artifact to delete.'

        field :artifact,
          Types::Ci::JobArtifactType,
          null: true,
          description: 'Deleted artifact.'

        def find_object(id:)
          GlobalID::Locator.locate(id)
        end

        def resolve(id:)
          artifact = authorized_find!(id: id)

          if artifact.destroy
            audit_destroy(artifact)
            { errors: [] }
          else
            { errors: artifact.errors.full_messages }
          end
        end

        private

        def audit_destroy(artifact)
          # overridden in EE
        end
      end
    end
  end
end

Mutations::Ci::JobArtifact::Destroy.prepend_mod_with('Mutations::Ci::JobArtifact::Destroy')
