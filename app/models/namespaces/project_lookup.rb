# frozen_string_literal: true

module Namespaces
  class ProjectLookup
    def self.group_by_namespace_traversal_ids(project_batch)
      ::Project.id_in(project_batch)
        .with_namespace
        .pluck(:id, 'namespaces.traversal_ids') # rubocop: disable Database/AvoidUsingPluckWithoutLimit -- caller passes a batch
        .group_by(&:last)
        .transform_values { |projects| projects.map(&:first) }
    end

    def self.root_namespace_ids_by_project_ids(project_ids)
      return {} if project_ids.blank?

      project_ids.each_slice(::Project::MAX_PLUCK).each_with_object({}) do |ids_batch, result|
        result.merge!(
          ::Project.id_in(ids_batch)
            .joins(:namespace)
            .pluck(:id, Arel.sql('namespaces.traversal_ids[1]')) # rubocop: disable Database/AvoidUsingPluckWithoutLimit -- ids are sliced by MAX_PLUCK
            .to_h
        )
      end
    end

    def self.root_namespace_id_subquery(project_ids)
      ::Namespace
        .where(id: ::Project.id_in(project_ids).select(:namespace_id))
        .select(Arel.sql('namespaces.traversal_ids[1]'))
    end

    def self.root_ids_for(project_ids)
      namespace_ids = ::Project.id_in(project_ids)
        .limit(::Project::MAX_PLUCK)
        .distinct
        .pluck(:namespace_id) # rubocop: disable Database/AvoidUsingPluckWithoutLimit -- limited by MAX_PLUCK above

      return [] if namespace_ids.empty?

      ::Namespace.root_ids_for(namespace_ids)
    end
  end
end
