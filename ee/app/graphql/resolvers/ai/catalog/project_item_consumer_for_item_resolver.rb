# frozen_string_literal: true

module Resolvers
  module Ai
    module Catalog
      class ProjectItemConsumerForItemResolver < BaseResolver
        description 'AI Catalog item configuration for the given item in a project.'

        type ::Types::Ai::Catalog::ItemConsumerType, null: true

        argument :id,
          ::Types::GlobalIDType[::Ai::Catalog::Item],
          required: true,
          description: 'Global ID of the catalog item to return the configuration of.'

        argument :include_inherited,
          GraphQL::Types::Boolean,
          required: false,
          default_value: true,
          description: "Include a configuration inherited from the project's top-level group, when the project " \
            'has no configuration of its own. Defaults to `true`. Has no effect when the ' \
            '`ai_catalog_group_inherited_consumers` feature flag is disabled.'

        def resolve(id:, include_inherited:)
          context.scoped_set!(:ai_catalog_authorizing_project, object)

          BatchLoader::GraphQL.for([object, id.model_id.to_i])
            .batch(key: include_inherited) do |project_item_pairs, loader, args|
            consumers = ::Ai::Catalog::ProjectItemConsumersLookup
              .new(project_item_pairs, include_inherited: args[:key]).execute
            preload_max_access_in_groups(consumers.values.select(&:inheritance?).map(&:group).uniq)

            consumers.each do |(project, item_id), consumer|
              consumer.project = project if consumer.project_id

              loader.call([project, item_id], consumer)
            end
          end
        end

        private

        def preload_max_access_in_groups(groups)
          return if groups.empty?

          ::Preloaders::UserMaxAccessLevelInGroupsPreloader.new(groups, current_user).execute
        end
      end
    end
  end
end
