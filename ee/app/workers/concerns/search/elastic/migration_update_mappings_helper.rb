# frozen_string_literal: true

module Search
  module Elastic
    module MigrationUpdateMappingsHelper
      include Search::Elastic::IndexName

      def migrate
        if completed?
          log "Skipping updating #{index_name} mapping migration since it is already applied"
          return
        end

        log "Adding #{new_mappings.inspect} to #{index_name} mapping"
        update_mapping!(index_name, { properties: new_mappings })
      end

      def completed?
        helper.refresh_index(index_name: index_name)

        mappings = helper.get_mapping(index_name: index_name)

        mapped?(new_mappings, mappings)
      end

      private

      # @note Recurses into `properties` so that a sub-field added to an already mapped object is checked too.
      def mapped?(expected, actual)
        expected.all? do |name, definition|
          current = actual[name.to_s]
          next false unless current

          properties = definition.with_indifferent_access[:properties]
          properties.blank? || mapped?(properties, current['properties'] || {})
        end
      end

      def new_mappings
        raise NotImplementedError
      end

      def update_mapping!(index_name, mappings)
        helper.update_mapping(index_name: index_name, mappings: mappings)
      end
    end
  end
end
