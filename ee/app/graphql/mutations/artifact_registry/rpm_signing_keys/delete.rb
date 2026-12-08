# frozen_string_literal: true

module Mutations
  module ArtifactRegistry
    module RpmSigningKeys
      class Delete < Base
        graphql_name 'ArtifactRegistryRpmSigningKeyDelete'
        description 'Permanently deletes an RPM signing key of the Artifact Registry namespace of the ' \
          'organization. Refused while a repository selects the key, including a deleted repository not ' \
          'yet purged, and while the key is the default and other keys exist. Deleting an already-absent ' \
          'key still succeeds, with `deleted` false. Not available if the `artifact_registry_ui` or ' \
          '`artifact_registry_go_debian_rpm` feature flag is disabled.'

        # Artifact Registry performs the per-operation authorization check, and this
        # mutation owns no group or project to scope a token against.
        authorize_granular_token skip_reason: :external_service_authorizes

        argument :id, GraphQL::Types::ID, # rubocop:disable Graphql/IDType -- AR-native ID, not a GitLab global ID
          required: true,
          description: 'ID of the signing key in Artifact Registry. Not a GitLab global ID.'

        field :deleted, GraphQL::Types::Boolean,
          null: true,
          description: 'Whether Artifact Registry deleted a key. Only meaningful when `errors` is empty. ' \
            'False when Artifact Registry answered not found: the key was already absent, or Artifact Registry ' \
            'did not resolve the namespace or the caller cannot read it. False does not mean the key is gone.'

        def resolve_artifact_registry(id:)
          { deleted: artifact_registry_client.delete_rpm_signing_key(slug: artifact_registry_slug, id: id) }
        end
      end
    end
  end
end
