# frozen_string_literal: true

module Types
  module Ai
    module Catalog
      class SoftwareFactoryVersionType < ::Types::BaseObject
        graphql_name 'AiCatalogSoftwareFactoryVersion'
        description 'An AI catalog Software Factory version.'
        authorize :read_ai_catalog_item
        authorize_granular_token permissions: :read_ai_catalog_item, boundary: :project,
          boundary_type: :project

        implements ::Types::Ai::Catalog::VersionInterface

        field :definition, GraphQL::Types::String,
          null: true,
          method: :def_yaml_definition,
          experiment: { milestone: '19.7' },
          description: 'YAML definition of the Software Factory.'
      end
    end
  end
end
