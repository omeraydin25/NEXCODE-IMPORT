# frozen_string_literal: true

module Gitlab
  module BackgroundMigration
    # Deletes private saved views whose author was deleted before
    # https://gitlab.com/gitlab-org/gitlab/-/merge_requests/276191. They belong to a ghost user,
    # or have no author after a hard deletion. Subscriptions are removed by ON DELETE CASCADE.
    class DeleteOrphanedPrivateSavedViews < BatchedMigrationJob
      cursor :id
      operation_name :delete_orphaned_private_saved_views
      feature_category :planning_views

      GHOST_USER_TYPE = 5

      def perform
        each_sub_batch do |sub_batch|
          # Filtering sub_batch directly would apply its LIMIT after the filters and scan the whole job range.
          private_views = sub_batch.klass.where(id: sub_batch.select(:id)).where(private: true)
          author_ids = private_views.where.not(created_by_id: nil).distinct.pluck(:created_by_id)

          private_views.where(created_by_id: [nil, *ghost_user_ids(author_ids)]).delete_all
        end
      end

      private

      # @note Looked up separately to avoid joining saved_views (gitlab_main_org) with users (gitlab_main_user).
      #   Limited to the sub-batch authors because an instance has one ghost user per organization.
      def ghost_user_ids(author_ids)
        return [] if author_ids.empty?

        define_batchable_model(:users, connection: connection)
          .where(id: author_ids, user_type: GHOST_USER_TYPE)
          .pluck(:id)
      end
    end
  end
end
