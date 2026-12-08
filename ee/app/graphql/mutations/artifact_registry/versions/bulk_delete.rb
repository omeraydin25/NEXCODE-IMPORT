# frozen_string_literal: true

module Mutations
  module ArtifactRegistry
    module Versions
      class BulkDelete < Base
        graphql_name 'ArtifactRegistryVersionsBulkDelete'

        MAX_IDS = ::ArtifactRegistry::Guards::MAX_BULK_DELETE_BATCH

        # The generated reference puts this on one line, and the docs lint caps a line at 800 characters.
        description "Deletes up to #{MAX_IDS} versions of one package in an Artifact Registry repository, " \
          'each with its files. On a hosted repository, the delete is permanent. On a remote repository, it ' \
          'evicts cached versions. A virtual repository holds no versions, so the mutation returns not found ' \
          'in `errors`. The batch runs in the background, so the mutation reports acceptance rather than ' \
          'completion, and a version can still be listed until the batch reaches it. Re-read the version list ' \
          'to see the result. On a hosted npm repository, deleting a version also removes its dist-tags, and ' \
          "deleting a package's last version removes the package. Does not delete versions if the " \
          '`artifact_registry_ui` feature flag is disabled, or on a Go, RPM, or Debian repository if the ' \
          '`artifact_registry_go_debian_rpm` feature flag is disabled.'

        # Artifact Registry performs the per-operation authorization check, and this
        # mutation owns no group or project to scope a token against.
        authorize_granular_token skip_reason: :external_service_authorizes

        argument :name, GraphQL::Types::String,
          required: true,
          description: 'Name of the repository holding the package, unique within the organization.'

        argument :package_id, GraphQL::Types::ID, # rubocop:disable Graphql/IDType -- AR-native ID, not a GitLab global ID
          required: true,
          description: 'ID of the package holding the versions in Artifact Registry, as returned by the ' \
            '`id` field on a package. Not a GitLab global ID.'

        argument :ids, [GraphQL::Types::ID],
          required: true,
          validates: { length: { minimum: 1, maximum: MAX_IDS } },
          description: 'IDs of the versions to delete in Artifact Registry, as returned by the `id` field ' \
            "on a version. Not GitLab global IDs. Takes 1 to #{MAX_IDS} entries, and a repeated ID counts " \
            'toward the limit. IDs that name no version of the package are ignored. Pass the list as a ' \
            'variable: the query text is limited to 10,000 characters.'

        field :repository, ::Types::ArtifactRegistry::RepositoryType,
          null: true,
          # Base already checked this ability on the organization the payload is presented with. The
          # skip also covers the settings, rpmSettings and debianSettings children, whose bare
          # hashes have no policy, so the type check on them would raise rather than deny.
          skip_type_authorization: [:read_artifact_registry],
          description: 'Repository holding the deleted versions. Counters were read before the ' \
            'deletion applied, so they can lag its result. Null when the batch was refused or not accepted.'

        field :deleted_count, GraphQL::Types::Int,
          null: true,
          experiment: { milestone: '19.7' },
          description: 'Number of distinct versions the batch deleted, as Artifact Registry reports it. ' \
            'Null when the batch was refused or not accepted, or Artifact Registry returns no count.'

        def resolve_artifact_registry(name:, package_id:, ids:)
          repository = artifact_registry_client.repository(slug: artifact_registry_slug, name: name)
          raise_resource_not_available_error! if repository.nil?
          ensure_artifact_registry_format_enabled!(repository.format)

          unless repository.packages?
            errors << s_('ArtifactRegistry|Only package repositories have versions.')
            return
          end

          deleted_count = artifact_registry_client.bulk_delete_versions(
            slug: artifact_registry_slug,
            repository_name: name,
            format: repository.format,
            package_id: package_id,
            version_ids: ids
          )

          { repository: present_repository(repository), deleted_count: deleted_count }
        end
      end
    end
  end
end
