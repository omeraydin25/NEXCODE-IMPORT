# frozen_string_literal: true

module Mutations
  module ArtifactRegistry
    module Repositories
      # The delete sends destructive=true, so it removes every artifact the repository holds.
      # API callers get this cascade with no confirmation step of their own, unlike the UI modal.
      # The delete is idempotent: the client returns false for a repository that's already gone,
      # so no audit event is written.
      class Delete < Base
        graphql_name 'ArtifactRegistryRepositoryDelete'
        description 'Permanently deletes a repository in Artifact Registry and every artifact it holds. The ' \
          'delete cannot be undone. Deleting an already-absent repository still succeeds. Does not delete the ' \
          'repository if the `artifact_registry_ui` feature flag is disabled.'

        # Artifact Registry performs the per-operation authorization check, and this
        # mutation owns no group or project to scope a token against.
        authorize_granular_token skip_reason: :external_service_authorizes

        argument :name, GraphQL::Types::String,
          required: true,
          description: 'Name of the repository to delete, unique within the organization.'

        def resolve_artifact_registry(name:)
          deleted = artifact_registry_client.delete_repository(slug: artifact_registry_slug, name: name)

          if deleted
            audit_repository_change('artifact_registry_repository_deleted', repository_name: name) do
              { message: "Deleted Artifact Registry repository #{name}" }
            end
          end

          {}
        end
      end
    end
  end
end
