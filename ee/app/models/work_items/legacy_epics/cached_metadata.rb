# frozen_string_literal: true

module WorkItems
  module LegacyEpics
    # Collects the legacy epic ids whose cached metadata must be refreshed
    # after a group or project is destroyed.
    module CachedMetadata
      EPIC_BATCH_SIZE = 500
      ISSUE_BATCH_SIZE = 500

      class << self
        # Parent epics in other groups lose a child epic when the group is destroyed.
        #
        # @param group [Group]
        # @return [Array<Integer>]
        def parent_epic_ids_outside(group)
          ids = Set.new
          group.epics.has_parent.each_batch(of: EPIC_BATCH_SIZE, column: :iid) do |batch|
            ids += ::Epic.id_in(batch.select(:parent_id)).where.not(group_id: group.id).limit(EPIC_BATCH_SIZE)
              .pluck(:id)
          end

          ids.to_a
        end

        # @param project [Project]
        # @return [Array<Integer>]
        def epic_ids_for_project_issues(project)
          epic_ids = Set.new
          project.issues.each_batch(of: ISSUE_BATCH_SIZE, column: :iid) do |batch|
            epic_ids += ::EpicIssue.where(issue_id: batch).limit(ISSUE_BATCH_SIZE).pluck(:epic_id)
          end

          epic_ids.to_a
        end
      end
    end
  end
end
