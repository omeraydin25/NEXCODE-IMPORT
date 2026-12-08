# frozen_string_literal: true

module Resolvers
  module ArtifactRegistry
    class VersionSelectionResolver < BaseResolver
      include ::ArtifactRegistry::FiltersLists
      include ::ArtifactRegistry::ResolvesOnArtifact
      include ::ArtifactRegistry::ResolvesSelection

      type ::Types::ArtifactRegistry::VersionSelectionType, null: true

      accepts_list_filters noun: 'versions', milestone: '19.7', search: true

      argument :sort, ::Types::ArtifactRegistry::VersionSortEnum,
        required: false,
        default_value: VersionsResolver::DEFAULT_SORT,
        replace_null_with_default: true,
        experiment: { milestone: '19.7' },
        description: 'Sort versions by the criteria, as the versions connection does. ' \
          'Defaults to publication date descending.'

      private

      # @param sort [Hash{Symbol => String}] the sort key and order
      # @param filters [Hash{Symbol => Object}] the list filters, under the client keywords
      # @return [ArtifactRegistry::Selection, nil]
      def resolve_artifact_registry(sort:, **filters)
        spend_selection_budget!

        artifact_registry_client.versions_selection(
          slug: artifact_registry_slug,
          repository_name: presented_repository.name,
          format: presented_repository.format,
          package_id: presented_artifact.id,
          **sort,
          **filters
        )
      end
    end
  end
end
