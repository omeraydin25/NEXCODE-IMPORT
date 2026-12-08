# frozen_string_literal: true

module Types
  module Sbom
    class DependencyType < BaseObject
      graphql_name 'Dependency'
      description 'A software dependency used by a project'

      implements Types::Sbom::DependencyInterface

      authorize :read_dependency

      field :has_dependency_paths, GraphQL::Types::Boolean,
        null: false, description: 'Indicates whether the dependency has any dependency paths.',
        method: :has_dependency_paths?, experiment: { milestone: '18.4' }

      field :tracked_refs_count, GraphQL::Types::Int,
        null: false, description: 'Number of tracked refs (branches or tags) associated with the dependency.',
        experiment: { milestone: '19.2' }

      def tracked_refs_count
        object.occurrence_refs.size
      end

      def vulnerability_count
        ::BatchLoader::GraphQL.for(object.id).batch(default_value: 0) do |occurrence_ids, loader|
          ::Sbom::OccurrencesVulnerability.vulnerability_counts_by_occurrence(occurrence_ids)
            .each { |id, count| loader.call(id, count) }
        end
      end
    end
  end
end
