# frozen_string_literal: true

module Ai
  module Catalog
    module Preloaders
      # Preloads the records that `Ai::Catalog::ItemPolicy` and `Types::ProjectType` read for each item,
      # so authorizing a page of items does not walk project -> namespace -> root ancestor per item.
      class ItemPolicyPreloader
        def initialize(items, current_user)
          @items = items
          @current_user = current_user
        end

        def execute
          ActiveRecord::Associations::Preloader.new(records: items, associations: :organization).call
          preload_projects
        end

        private

        attr_reader :items, :current_user

        def preload_projects
          project_ids = items.filter_map(&:project_id).uniq
          return if project_ids.empty?

          projects = ::Project.id_in(project_ids).to_a
          ::Preloaders::ProjectPolicyPreloader.new(projects, current_user).execute
          ActiveRecord::Associations::Preloader.new(
            records: projects,
            associations: [:route, :project_setting, :project_namespace, { namespace: :route }]
          ).call

          preload_root_ancestors(projects)

          projects_by_id = projects.index_by(&:id)
          items.each do |item|
            item.association(:project).target = projects_by_id[item.project_id]
          end
        end

        # `Gitlab::Llm::StageCheck` reads the plan and settings of each project's root ancestor.
        def preload_root_ancestors(projects)
          root_ancestors = projects.filter_map(&:root_ancestor).select(&:group_namespace?).uniq
          return if root_ancestors.empty?

          ActiveRecord::Associations::Preloader.new(records: root_ancestors, associations: :namespace_settings).call
          ::Gitlab::GroupPlansPreloader.new.preload(root_ancestors)
        end
      end
    end
  end
end
