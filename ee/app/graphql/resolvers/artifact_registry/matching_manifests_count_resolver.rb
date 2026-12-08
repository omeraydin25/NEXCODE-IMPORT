# frozen_string_literal: true

module Resolvers
  module ArtifactRegistry
    class MatchingManifestsCountResolver < BaseResolver
      include ::ArtifactRegistry::FiltersLists

      # The image type is also the images list element, where a count per row would be a request per row.
      extension ::Gitlab::Graphql::Limit::FieldCallCount, limit: 1

      type ::Types::ArtifactRegistry::ListCountType, null: true

      accepts_list_filters noun: 'manifests', milestone: '19.7', search: false

      argument :include_referrers, GraphQL::Types::Boolean,
        required: false,
        default_value: false,
        replace_null_with_default: true,
        experiment: { milestone: '19.7' },
        description: 'Count referrer manifests too. Defaults to false, matching the manifests connection.'

      private

      # @note Every failed read resolves null with no error, so a count never fails the list it sits beside.
      # @param include_referrers [Boolean]
      # @param filters [Hash{Symbol => Object}] the list filters, under the client keywords
      # @return [ArtifactRegistry::ListCount, nil]
      def resolve_artifact_registry(include_referrers:, **filters)
        artifact_registry_client.manifests_count(
          slug: artifact_registry_slug,
          repository_name: presented_repository.name,
          format: presented_repository.format,
          image_id: presented_artifact.id,
          include_referrers: include_referrers,
          **filters
        )
      # A namespace in a state the platform set is expected, not an outage, so it is not tracked.
      rescue ::ArtifactRegistry::Client::NamespaceStateError
        nil
      # The client reports a refusal Artifact Registry sent, but not one raised before any request.
      rescue ::ArtifactRegistry::Client::AuthorizationError => e
        ::Gitlab::ErrorTracking.log_exception(e) if e.status.nil?
        nil
      # The client reported it when it raised it.
      rescue ::ArtifactRegistry::Client::UnavailableError
        nil
      rescue ::ArtifactRegistry::Client::Error => e
        ::Gitlab::ErrorTracking.log_exception(e, request_id: e.request_id)
        nil
      end

      # @return [Organizations::Organization]
      def artifact_registry_organization
        presented_artifact.organization
      end

      # @return [ArtifactRegistry::RepositoryPresenter]
      def presented_repository
        presented_artifact.repository
      end

      # @note `Resolvers::BaseResolver#object` unwraps the presenter, dropping the repository and organization.
      # @return [ArtifactRegistry::ArtifactPresenter]
      def presented_artifact
        @object
      end
    end
  end
end
