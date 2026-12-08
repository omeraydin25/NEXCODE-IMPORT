# frozen_string_literal: true

module Ai
  module Catalog
    module SoftwareFactories
      # Builds the item Publish saves, without saving it.
      class ItemBuilder
        DEFAULT_VISIBILITY = 'private'

        def initialize(item:, project:, current_user:, configuration:)
          @item = item
          @project = project
          @current_user = current_user
          @configuration = configuration
        end

        def build
          return new_item unless item

          return item if item.latest_version.definition['yaml_definition'] == configuration.yaml

          item.assign_attributes(catalog_attributes)
          item.build_new_version(version_attributes.merge(version: item.next_version_number))
          item
        end

        private

        attr_reader :item, :project, :current_user, :configuration

        def new_item
          new_item = ::Ai::Catalog::Item.new(
            item_type: ::Ai::Catalog::Item::SOFTWARE_FACTORY_TYPE,
            organization: project.organization,
            project: project,
            **catalog_attributes
          )
          new_item.build_new_version(version_attributes.merge(version: ::Ai::Catalog::BaseService::DEFAULT_VERSION))
          new_item
        end

        def catalog_attributes
          {
            name: configuration.name,
            description: configuration.description.presence ||
              format('Software Factory for %{project}', project: project.name),
            visibility: configuration.visibility || DEFAULT_VISIBILITY
          }
        end

        def parser
          ::Gitlab::Ai::DapFactory::ProjectConfiguration::Parsers.for_schema(configuration.schema)
        end

        def version_attributes
          {
            schema_version: parser::ITEM_SCHEMA_VERSION,
            definition: parser.dump(configuration),
            release_date: Time.current,
            created_by: current_user
          }
        end
      end
    end
  end
end
