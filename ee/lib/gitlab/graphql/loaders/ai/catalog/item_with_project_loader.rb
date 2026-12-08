# frozen_string_literal: true

module Gitlab
  module Graphql
    module Loaders
      module Ai
        module Catalog
          # Batches, for every catalog item on the page, the project and organization that
          # `Ai::Catalog::ItemPolicy` and `Types::ProjectType` read, so `project` and
          # `userPermissions` stop walking project -> namespace -> root ancestor per item.
          class ItemWithProjectLoader
            def initialize(item, current_user)
              @item = item
              @current_user = current_user
            end

            def find
              BatchLoader::GraphQL.for(item).batch(key: current_user) do |items, loader, args|
                # Skip items with a loaded project and route: `ItemPolicyPreloader` loaded them and the policy data.
                # `ItemConsumerType#item` also loads the route, but not the policy data:
                # https://gitlab.com/gitlab-org/gitlab/-/issues/644979
                items_for_preload = items.reject do |record|
                  association = record.association(:project)
                  association.loaded? && (association.target.nil? || association.target.association(:route).loaded?)
                end

                # For a single item the preloader runs more queries than it saves.
                if items_for_preload.size > 1
                  ::Ai::Catalog::Preloaders::ItemPolicyPreloader.new(items_for_preload, args[:key]).execute
                end

                items.each { |record| loader.call(record, record) }
              end
            end

            private

            attr_reader :item, :current_user
          end
        end
      end
    end
  end
end
