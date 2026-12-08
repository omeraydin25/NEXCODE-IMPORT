# frozen_string_literal: true

module Resolvers
  module ArtifactRegistry
    class DebianSigningKeysResolver < BaseResolver
      include ::ArtifactRegistry::PaginatesLists
      include ::ArtifactRegistry::ResolvesOnRegistry
      include ::ArtifactRegistry::GatesGoDebianRpm

      # Bounds aliased re-selection per field (see gitlab-org/gitlab#624954).
      extension ::Gitlab::Graphql::Limit::FieldCallCount, limit: 1

      type ::Types::ArtifactRegistry::DebianSigningKeyType.connection_type, null: true

      private

      def resolve_artifact_registry(first: nil, last: nil, before: nil, after: nil)
        page = artifact_registry_client.debian_signing_keys(
          slug: presented_registry.slug,
          **artifact_registry_pagination(first: first, last: last, before: before, after: after)
        )

        return unless page

        artifact_registry_connection(page)
      end
    end
  end
end
