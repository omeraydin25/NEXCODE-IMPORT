# frozen_string_literal: true

module Mutations
  module ArtifactRegistry
    module Repositories
      # Name and format are immutable, so name is identity only and format is not
      # exposed. Only supplied fields are forwarded, leaving an omitted field
      # untouched rather than cleared.
      class Update < Base
        graphql_name 'ArtifactRegistryRepositoryUpdate'
        description 'Updates a repository in Artifact Registry. Artifact Registry writes the ' \
          'metadata fields and the settings in one transaction, so a failed update applies none ' \
          'of the changes. Does not update the repository if the `artifact_registry_ui` feature flag ' \
          'is disabled, or if `rpmSettings` is supplied and the `artifact_registry_go_debian_rpm` ' \
          'feature flag is disabled.'

        include ::ArtifactRegistry::AcceptsRemoteSettings
        include ::ArtifactRegistry::AcceptsUpstreamRepositoryIds
        include ::ArtifactRegistry::AcceptsRpmSettings

        validates mutually_exclusive: %i[settings rpm_settings]

        # Artifact Registry performs the per-operation authorization check, and this
        # mutation owns no group or project to scope a token against.
        authorize_granular_token skip_reason: :external_service_authorizes

        argument :name, GraphQL::Types::String,
          required: true,
          description: 'Name of the repository to update, unique within the organization. Cannot be changed.'

        # A repository always has a visibility, so unlike description there is no
        # null that means "clear it".
        argument :visibility, ::Types::ArtifactRegistry::RepositoryVisibilityEnum,
          required: false,
          validates: { allow_null: false },
          description: 'Who can read the repository.'

        argument :description, GraphQL::Types::String,
          required: false,
          description: 'Human-readable description of the repository.'

        field :repository, ::Types::ArtifactRegistry::RepositoryType,
          null: true,
          # Artifact Registry authorized the update, and Base already checked this ability on the organization.
          # The skip also covers the settings, rpmSettings and debianSettings children, whose bare hashes have
          # no policy, so the type check on them would raise rather than deny.
          skip_type_authorization: [:read_artifact_registry],
          description: 'Repository updated. Null when the update was not applied.'

        def resolve_artifact_registry(name:, **writable)
          ensure_artifact_registry_format_enabled!('rpm') if writable.key?(:rpm_settings)

          changes = writable.slice(:visibility, :description, :settings, :rpm_settings, :upstream_repository_ids)

          repository = artifact_registry_client.update_repository(
            slug: artifact_registry_slug,
            name: name,
            **changes
          )

          audit_repository_change('artifact_registry_repository_updated', repository_name: name) do
            # Field names only: settings can hold upstream credentials.
            changed_fields = changes.keys.map(&:to_s)

            {
              message: "Updated Artifact Registry repository #{name}: #{changed_fields.join(', ')}",
              additional_details: { repository_id: repository.id, changed_fields: changed_fields,
                                    visibility: repository.visibility }
            }
          end

          { repository: present_repository(repository) }
        end
      end
    end
  end
end
