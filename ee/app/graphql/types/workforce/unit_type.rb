# frozen_string_literal: true

module Types
  module Workforce
    # Reached only through WorkforceHierarchy. A per-unit check would load the group for every row.
    class UnitType < BaseObject # rubocop:disable Graphql/AuthorizeTypes -- authorized by the parent hierarchy
      graphql_name 'WorkforceUnit'
      description 'A unit in a workforce hierarchy, such as a supervisory organization.'

      authorize_granular_token parent_authorizes: :read_workforce_hierarchy

      field :id, ::Types::GlobalIDType[::Workforce::Unit],
        null: false,
        experiment: { milestone: '19.7' },
        description: 'Global ID of the workforce unit.'

      field :name, GraphQL::Types::String,
        null: false,
        experiment: { milestone: '19.7' },
        description: 'Name of the workforce unit, as set in the HR system.'

      field :type, GraphQL::Types::String,
        null: false,
        method: :unit_type,
        experiment: { milestone: '19.7' },
        description: 'Type of the workforce unit.'

      field :parent_id, ::Types::GlobalIDType[::Workforce::Unit],
        null: true,
        experiment: { milestone: '19.7' },
        description: 'Global ID of the parent unit. Null for a root unit. ' \
          'The parent can be a unit of another type when the source tree mixes types; ' \
          'such a parent is not in a type-filtered list.'

      def parent_id
        parent = object.traversal_ids[-2]
        return unless parent

        ::Gitlab::GlobalId.build(model_name: ::Workforce::Unit.name, id: parent)
      end
    end
  end
end
