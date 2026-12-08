# frozen_string_literal: true

module Mutations
  module ArtifactRegistry
    module RpmSigningKeys
      class SetDefault < Base
        graphql_name 'ArtifactRegistryRpmSigningKeySetDefault'
        description 'Makes an RPM signing key the default of the Artifact Registry namespace of the ' \
          'organization. The previous default stops being the default. Repositories keep the keys they ' \
          'selected. Not available if the `artifact_registry_ui` or `artifact_registry_go_debian_rpm` ' \
          'feature flag is disabled.'

        # Artifact Registry performs the per-operation authorization check, and this
        # mutation owns no group or project to scope a token against.
        authorize_granular_token skip_reason: :external_service_authorizes

        argument :id, GraphQL::Types::ID, # rubocop:disable Graphql/IDType -- AR-native ID, not a GitLab global ID
          required: true,
          description: 'ID of the signing key in Artifact Registry. Not a GitLab global ID.'

        field :signing_key, ::Types::ArtifactRegistry::RpmSigningKeyType,
          null: true,
          # Artifact Registry authorized the change before returning the key, a plain value with no policy.
          skip_type_authorization: [:read_artifact_registry],
          description: 'Signing key, now the default. Null when the change was not applied.'

        def resolve_artifact_registry(id:)
          signing_key = artifact_registry_client.set_default_rpm_signing_key(slug: artifact_registry_slug, id: id)

          { signing_key: signing_key }
        end
      end
    end
  end
end
