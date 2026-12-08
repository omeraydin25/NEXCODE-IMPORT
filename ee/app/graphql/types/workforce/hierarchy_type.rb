# frozen_string_literal: true

module Types
  module Workforce
    class HierarchyType < BaseObject
      graphql_name 'WorkforceHierarchy'
      description 'The workforce hierarchy of a tenant.'

      authorize :read_workforce_hierarchy
      authorize_granular_token permissions: :read_workforce_hierarchy, boundary: :group, boundary_type: :group

      field :id, ::Types::GlobalIDType[::Workforce::Hierarchy],
        null: false,
        experiment: { milestone: '19.7' },
        description: 'Global ID of the workforce hierarchy.'

      field :group, ::Types::GroupType,
        null: true,
        experiment: { milestone: '19.7' },
        description: 'Tenant root group that owns the hierarchy.'

      field :units, ::Types::Workforce::UnitType.connection_type,
        null: true,
        resolver: ::Resolvers::Workforce::UnitsResolver,
        max_page_size: 1_000,
        experiment: { milestone: '19.7' },
        description: 'Units of the hierarchy as a flat list, ordered by ID. Build the tree from `parentId`.'
    end
  end
end
