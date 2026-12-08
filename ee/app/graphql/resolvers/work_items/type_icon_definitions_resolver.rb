# frozen_string_literal: true

module Resolvers
  module WorkItems
    class TypeIconDefinitionsResolver < BaseResolver
      type [::Types::WorkItems::IconDefinitionType], null: false

      authorize_granular_token permissions: :read_work_item_type, boundary: :user, boundary_type: :user

      def resolve
        return [] unless License.feature_available?(:configurable_work_item_types)

        ::WorkItems::TypesFramework::IconDefinitions::ICON_DEFINITIONS
      end
    end
  end
end
