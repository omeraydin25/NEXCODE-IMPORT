# frozen_string_literal: true

module Search
  module Elastic
    # Re-indexes every document under a group that moved to a different organization so its
    # `organization_id` and `organization_traversal_ids` are rebuilt from the new organization.
    #
    # The transfer only rewrites `organization_id` via `update_all`, so no model callback fires
    # and no document is removed: the group stays top-level, which leaves `traversal_ids` and
    # routing untouched. Every affected document therefore needs an upsert, never a delete.
    class OrganizationTransferredEventWorker
      include Gitlab::EventStore::Subscriber
      include Search::Worker
      include OrganizationTransferReindexing
      prepend ::Geo::SkipSecondary

      data_consistency :delayed
      urgency :low
      pause_control :advanced_search
      idempotent!
      deduplicate :until_executed, if_deduplicated: :reschedule_once
      defer_on_database_health_signal :gitlab_main,
        [:namespaces, :projects, :project_namespaces, :milestones], 10.minutes

      BATCH_SIZE = 100

      # Group-owned documents that carry organization fields.
      GROUP_ASSOCIATIONS = %i[epics milestones work_items].freeze

      def handle_event(event)
        return true unless Gitlab::CurrentSettings.elasticsearch_indexing?

        group_id = event.event_data[:group_id]
        group = Group.find_by_id(group_id)
        return if group.nil?

        # Only rows that already carry the new organization have actually moved.
        # TopLevelGroupService moves the root group row alone and publishes straight away;
        # its descendants and their projects follow later under their own event. Without
        # this filter that first event would re-index, and force a repository re-index of,
        # an entire tree that has not changed yet, and the second event would do it again.
        organization_id = event.event_data[:new_organization_id]

        cursor = { current_id: group_id, depth: [group_id] }
        iterator = ::Gitlab::Database::NamespaceEachBatch.new(namespace_class: Namespace, cursor: cursor)
        iterator.each_batch(of: BATCH_SIZE) do |ids|
          track_groups(ids, organization_id)
          track_projects(ids, organization_id)
        end
      end

      private

      def track_groups(namespace_ids, organization_id)
        groups = ::Group.id_in(namespace_ids).in_organization(organization_id).select(&:use_elasticsearch?)
        return if groups.empty?

        ::Elastic::ProcessBookkeepingService.track!(*groups)
        ::Elastic::ProcessBookkeepingService.maintain_indexed_namespace_associations!(
          *groups, associations_to_index: GROUP_ASSOCIATIONS
        )

        groups.each { |group| reindex_wiki(group) }
      end

      def track_projects(namespace_ids, organization_id)
        ::Project.by_project_namespace(namespace_ids).in_organization(organization_id)
          .with_namespace.find_each do |project|
          reindex_project(project)
        end
      end
    end
  end
end
