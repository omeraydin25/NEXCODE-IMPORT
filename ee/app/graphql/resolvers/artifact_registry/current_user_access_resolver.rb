# frozen_string_literal: true

module Resolvers
  module ArtifactRegistry
    class CurrentUserAccessResolver < ::Resolvers::BaseResolver
      include ::Gitlab::Graphql::Authorize::AuthorizeResource
      include ::ArtifactRegistry::MapsLookupErrors
      include ::ArtifactRegistry::ResolvesOnRepository

      extension ::Gitlab::Graphql::Limit::FieldCallCount, limit: 1

      type ::Types::ArtifactRegistry::CurrentUserAccessType, null: true

      def resolve
        result = ::ArtifactRegistry::CurrentUserAccessService.new(
          current_user: current_user,
          organization: artifact_registry_organization
        ).execute

        raise_lookup_error!(result) if result.error?

        result.payload
      end
    end
  end
end
