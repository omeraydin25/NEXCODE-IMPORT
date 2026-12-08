# frozen_string_literal: true

module Mutations
  module ArtifactRegistry
    module Repositories
      class DeleteArtifacts < Base
        graphql_name 'ArtifactRegistryRepositoryArtifactsDelete'
        description 'Deletes every artifact of an Artifact Registry repository. ' \
          'Permanently deletes published artifacts on a hosted repository and evicts cached ' \
          'artifacts on a remote repository, following the kind of the repository addressed. ' \
          'On a hosted repository, the delete cannot be undone. ' \
          'Artifact Registry accepts the request rather than completing it, so the mutation ' \
          'reports acceptance rather than completion. Re-read the artifact list to see the result. ' \
          'Does not delete the artifacts if the `artifact_registry_ui` feature flag is disabled, ' \
          'or on a Go, RPM, or Debian repository if the `artifact_registry_go_debian_rpm` feature flag is disabled.'

        # Artifact Registry performs the per-operation authorization check, and this
        # mutation owns no group or project to scope a token against.
        authorize_granular_token skip_reason: :external_service_authorizes

        argument :name, GraphQL::Types::String,
          required: true,
          description: 'Name of the repository whose artifacts are deleted, unique within the organization.'

        field :repository, ::Types::ArtifactRegistry::RepositoryType,
          null: true,
          # Base already checked this ability on the organization the payload is presented with. The
          # skip also covers the settings, rpmSettings and debianSettings children, whose bare
          # hashes have no policy, so the type check on them would raise rather than deny.
          skip_type_authorization: [:read_artifact_registry],
          description: 'Repository the deletion targeted. Counters were read before the deletion ' \
            'applied, so they can lag its result. Null when the deletion was not applied.'

        def resolve_artifact_registry(name:)
          # One read serves twice: it supplies the route's format and it is the payload. A nil is a
          # 404, raised as not-available so a hidden repository is not confirmed to exist.
          repository = artifact_registry_client.repository(slug: artifact_registry_slug, name: name)
          raise_resource_not_available_error! if repository.nil?
          ensure_artifact_registry_format_enabled!(repository.format)

          artifact_registry_client.bulk_delete_artifacts(
            slug: artifact_registry_slug,
            repository_name: name,
            format: repository.format
          )

          audit_repository_change('artifact_registry_repository_artifacts_deleted', repository_name: name) do
            {
              message: "Requested deletion of every artifact in Artifact Registry repository #{name}",
              additional_details: { repository_id: repository.id, format: repository.format, kind: repository.kind }
            }
          end

          { repository: present_repository(repository) }
        end
      end
    end
  end
end
