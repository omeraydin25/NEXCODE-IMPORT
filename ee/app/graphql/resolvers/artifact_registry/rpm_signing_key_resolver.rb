# frozen_string_literal: true

module Resolvers
  module ArtifactRegistry
    class RpmSigningKeyResolver < BaseResolver
      include ::ArtifactRegistry::ResolvesOnRegistry
      include ::ArtifactRegistry::GatesGoDebianRpm

      # Bounds aliased re-selection per field (see gitlab-org/gitlab#624954).
      extension ::Gitlab::Graphql::Limit::FieldCallCount, limit: 1

      type ::Types::ArtifactRegistry::RpmSigningKeyType, null: true

      argument :id, GraphQL::Types::ID, # rubocop:disable Graphql/IDType -- AR-native ID, not a GitLab global ID
        required: true,
        description: 'ID of the signing key in Artifact Registry.'

      private

      def resolve_artifact_registry(id:)
        artifact_registry_client.rpm_signing_key(slug: presented_registry.slug, id: id)
      end
    end
  end
end
