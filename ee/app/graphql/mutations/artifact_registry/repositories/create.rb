# frozen_string_literal: true

module Mutations
  module ArtifactRegistry
    module Repositories
      class Create < Base
        graphql_name 'ArtifactRegistryRepositoryCreate'
        description 'Creates a repository in Artifact Registry. Does not create the repository if the ' \
          '`artifact_registry_ui` feature flag is disabled, or for a Go, RPM, or Debian repository if the ' \
          '`artifact_registry_go_debian_rpm` feature flag is disabled.'

        include ::ArtifactRegistry::AcceptsRemoteSettings
        include ::ArtifactRegistry::AcceptsUpstreamRepositoryIds
        include ::ArtifactRegistry::AcceptsRpmSettings

        validates mutually_exclusive: %i[settings rpm_settings debian_settings]

        # Artifact Registry performs the per-operation authorization check, and this
        # mutation owns no group or project to scope a token against.
        authorize_granular_token skip_reason: :external_service_authorizes

        argument :name, GraphQL::Types::String,
          required: true,
          description: 'Name of the repository, unique within the organization.'

        argument :format, ::Types::ArtifactRegistry::RepositoryFormatEnum,
          required: true,
          description: 'Package format the repository holds. Cannot be changed after creation.'

        # Omit these to take Artifact Registry's default. An explicit null would
        # otherwise be dropped silently rather than defaulting or erroring.
        argument :kind, ::Types::ArtifactRegistry::RepositoryKindEnum,
          required: false,
          validates: { allow_null: false },
          description: 'How the repository sources its artifacts. Defaults to hosted in Artifact Registry.'

        argument :visibility, ::Types::ArtifactRegistry::RepositoryVisibilityEnum,
          required: false,
          validates: { allow_null: false },
          description: 'Who can read the repository.'

        argument :description, GraphQL::Types::String,
          required: false,
          description: 'Human-readable description of the repository.'

        argument :debian_settings, ::Types::ArtifactRegistry::DebianSettingsInputType,
          required: false,
          validates: { allow_null: false },
          experiment: { milestone: '19.7' },
          description: 'Signing key of a hosted Debian repository. Cannot be combined with `settings` or ' \
            '`rpmSettings`. Not available if the `artifact_registry_go_debian_rpm` feature flag is disabled.'

        field :repository, ::Types::ArtifactRegistry::RepositoryType,
          null: true,
          # Artifact Registry authorized the create, and Base already checked this ability on the organization.
          # The skip also covers the settings, rpmSettings and debianSettings children, whose bare hashes have
          # no policy, so the type check on them would raise rather than deny.
          skip_type_authorization: [:read_artifact_registry],
          description: 'Repository created. Null when the creation was not applied.'

        # rubocop:disable Metrics/ParameterLists -- each keyword maps to a distinct AR contract argument
        def resolve_artifact_registry(
          name:, format:, kind: nil, visibility: nil, description: nil, settings: nil,
          upstream_repository_ids: nil, rpm_settings: nil, debian_settings: nil
        )
          ensure_artifact_registry_format_enabled!(format)

          repository = artifact_registry_client.create_repository(
            slug: artifact_registry_slug,
            name: name,
            format: format,
            kind: kind,
            visibility: visibility,
            description: description,
            settings: settings,
            rpm_settings: rpm_settings,
            debian_settings: debian_settings,
            upstream_repository_ids: upstream_repository_ids
          )

          audit_repository_change('artifact_registry_repository_created', repository_name: name) do
            {
              message: "Created Artifact Registry repository #{name}",
              additional_details: { repository_id: repository.id, format: repository.format, kind: repository.kind,
                                    visibility: repository.visibility }
            }
          end

          { repository: present_repository(repository) }
        end
        # rubocop:enable Metrics/ParameterLists
      end
    end
  end
end
