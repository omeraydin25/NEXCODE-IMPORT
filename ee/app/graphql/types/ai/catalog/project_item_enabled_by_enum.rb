# frozen_string_literal: true

module Types
  module Ai
    module Catalog
      class ProjectItemEnabledByEnum < BaseEnum
        graphql_name 'AiCatalogProjectItemEnabledBy'
        description 'Ways an AI Catalog item can be enabled in a project.'

        value 'DIRECT',
          value: 'direct',
          description: 'Enabled directly in the project.'

        value 'GROUP_INHERITANCE',
          value: 'group_inheritance',
          description: "Enabled for all projects in the project's top-level group through group inheritance. " \
            'Matches no items unless the `ai_catalog_group_inherited_consumers` feature flag is enabled.'

        value 'NONE',
          value: 'none',
          description: 'Not enabled in any of the other ways.'
      end
    end
  end
end
