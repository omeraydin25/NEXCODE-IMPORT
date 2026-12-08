# frozen_string_literal: true

module Ai
  module Catalog
    # Finds the configuration in effect for each project and item pair: the project's own
    # configuration, or else the inheritance configuration on the project's top-level group.
    class ProjectItemConsumersLookup
      # @param project_item_pairs [Array<Array(Project, Integer)>] the `[project, item_id]` pairs to look up
      def initialize(project_item_pairs, include_inherited: true)
        @project_item_pairs = project_item_pairs
        @include_inherited = include_inherited
      end

      # @return [Hash{Array(Project, Integer) => Ai::Catalog::ItemConsumer}] the consumer
      #   for each `[project, item_id]` pair that has one
      def execute
        return {} if project_item_pairs.empty?

        root_ancestors_by_id = preload_root_ancestors
        project_consumers, inherited_consumers = load_consumers(root_ancestors_by_id)

        project_item_pairs.each_with_object({}) do |(project, item_id), consumers|
          consumer = project_consumers[[project.id, item_id]]
          consumer ||= inherited_consumers[[project.root_ancestor.id, item_id]]

          consumers[[project, item_id]] = consumer if consumer
        end
      end

      private

      attr_reader :project_item_pairs, :include_inherited

      def load_consumers(root_ancestors_by_id)
        project_pairs = project_item_pairs.map { |project, item_id| [project.id, item_id] }
        group_pairs = include_inherited ? root_group_item_pairs : []

        consumers = ItemConsumer.for_container_item_pairs(:project, project_pairs)
        if group_pairs.any?
          consumers = consumers.or(ItemConsumer.inheritance.for_container_item_pairs(:group, group_pairs))
        end

        consumers = consumers.with_items.to_a
        inherited_consumers = consumers.select(&:inheritance?)

        inherited_consumers.each { |consumer| consumer.group = root_ancestors_by_id[consumer.group_id] }

        [
          consumers.select(&:project_id).index_by { |consumer| [consumer.project_id, consumer.ai_catalog_item_id] },
          inherited_consumers.index_by { |consumer| [consumer.group_id, consumer.ai_catalog_item_id] }
        ]
      end

      def root_group_item_pairs
        project_item_pairs.filter_map do |project, item_id|
          root_ancestor = project.root_ancestor
          next unless root_ancestor.is_a?(::Group)
          next unless ::Feature.enabled?(:ai_catalog_group_inherited_consumers, root_ancestor)

          [root_ancestor.id, item_id]
        end.uniq
      end

      def preload_root_ancestors
        projects = project_item_pairs.map(&:first).uniq
        namespaces = projects.map(&:namespace)
        root_ancestors = ::Namespace.id_in(namespaces.map { |namespace| namespace.traversal_ids.first }.uniq).to_a

        ActiveRecord::Associations::Preloader.new(
          records: root_ancestors,
          associations: [:namespace_settings, :ai_settings, :organization]
        ).call

        ActiveRecord::Associations::Preloader.new(
          records: root_ancestors.grep(::Group),
          associations: :saml_provider
        ).call

        root_ancestors_by_id = root_ancestors.index_by(&:id)
        namespaces.each { |namespace| namespace.root_ancestor = root_ancestors_by_id[namespace.traversal_ids.first] }

        root_ancestors_by_id
      end
    end
  end
end
