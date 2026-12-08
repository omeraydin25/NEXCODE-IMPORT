# frozen_string_literal: true

module Resolvers
  module ArtifactRegistry
    # The versions list of a Maven or npm package.
    class FilteredVersionsResolver < VersionsResolver
      include ::ArtifactRegistry::FiltersLists

      type ::Types::ArtifactRegistry::VersionType.connection_type, null: true

      accepts_list_filters noun: 'versions', milestone: '19.7', search: true
    end
  end
end
