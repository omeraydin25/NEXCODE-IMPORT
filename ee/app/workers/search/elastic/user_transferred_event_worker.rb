# frozen_string_literal: true

module Search
  module Elastic
    # Re-indexes the documents affected when users move to a different organization, so their
    # `organization_id` and `organization_traversal_ids` are rebuilt from the new organization.
    #
    # Organizations::Transfer::UsersService moves the users, their personal namespaces, every
    # project in those namespaces and their personal snippets with `update_all`, so no model
    # callback fires. The namespaces stay top-level, which leaves `traversal_ids` and routing
    # untouched, so every affected document needs an upsert, never a delete.
    class UserTransferredEventWorker
      include Gitlab::EventStore::Subscriber
      include Search::Worker
      include OrganizationTransferReindexing
      prepend ::Geo::SkipSecondary

      data_consistency :delayed
      urgency :low
      pause_control :advanced_search
      idempotent!
      deduplicate :until_executed, if_deduplicated: :reschedule_once
      defer_on_database_health_signal :gitlab_main, [:users, :namespaces, :projects], 10.minutes

      def handle_event(event)
        return true unless Gitlab::CurrentSettings.elasticsearch_indexing?

        user_ids = event.event_data[:user_ids]
        return if user_ids.blank?

        # Only rows that still carry the new organization are tracked, so a redelivered event,
        # or one for a user who has since moved again, skips work the latest event will do.
        organization_id = event.event_data[:new_organization_id]

        track_users(user_ids, organization_id)
        track_personal_snippets(user_ids, organization_id)
        track_personal_projects(user_ids, organization_id)
      end

      private

      def track_users(user_ids, organization_id)
        ::User.id_in(user_ids).in_organization(organization_id).each_batch do |batch|
          ::Elastic::ProcessBookkeepingService.track!(*batch.select(&:maintaining_elasticsearch?))
        end
      end

      # Personal snippets move with their author and are indexed independently of any project,
      # so they are tracked here rather than through the project associations below.
      def track_personal_snippets(user_ids, organization_id)
        # rubocop:disable CodeReuse/ActiveRecord -- Snippet has no author scope; the query matches UsersService
        ::PersonalSnippet.where(author_id: user_ids, organization_id: organization_id).each_batch do |batch|
          ::Elastic::ProcessBookkeepingService.track!(*batch.select(&:maintaining_elasticsearch?))
        end
        # rubocop:enable CodeReuse/ActiveRecord
      end

      def track_personal_projects(user_ids, organization_id)
        ::Project.in_namespace(::Namespaces::UserNamespace.for_owner(user_ids))
          .in_organization(organization_id).find_each do |project|
          reindex_project(project)
        end
      end
    end
  end
end
