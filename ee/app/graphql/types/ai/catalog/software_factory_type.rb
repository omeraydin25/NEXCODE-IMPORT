# frozen_string_literal: true

module Types
  module Ai
    module Catalog
      class SoftwareFactoryType < ::Types::BaseObject
        graphql_name 'AiCatalogSoftwareFactory'
        description 'An AI catalog Software Factory.'
        authorize :read_ai_catalog_item
        authorize_granular_token permissions: :read_ai_catalog_item, boundary: :project,
          boundary_type: :project

        implements ::Types::Ai::Catalog::ItemInterface
      end
    end
  end
end
