# frozen_string_literal: true

module EE
  module Ci
    # DailyBuildGroupReportResultsFinder
    #
    # Extends DailyBuildGroupReportResultsFinder
    #
    # Added arguments:
    #   params:
    #     group: integer
    #     group_activity: boolean
    #
    module DailyBuildGroupReportResultsFinder
      extend ::Gitlab::Utils::Override
      include ::Gitlab::Utils::StrongMemoize

      override :execute
      def execute
        return super unless params[:group]
        return ::Ci::DailyBuildGroupReportResult.none unless query_allowed?
        return ::Ci::DailyBuildGroupReportResult.none if group_inactive?

        collection = ::Ci::DailyBuildGroupReportResult.by_group(params[:group])
        collection = collection.excluding_projects(inactive_project_ids) if inactive_project_ids.any?

        filter_report_results(collection)
      end

      private

      # @note When the group or an ancestor is archived or being deleted, every project in it is inactive.
      # @return [Boolean]
      def group_inactive?
        group = params[:group]

        group.self_or_ancestors_archived? || group.deletion_in_progress_or_scheduled_in_hierarchy_chain?
      end

      # @note Report results live in the CI database and projects in the main database, so they cannot
      #   be joined. Excluding the inactive projects keeps the ID list small, unlike listing active ones.
      # @return [Array<Integer>]
      def inactive_project_ids
        projects = ::Project.in_namespace(params[:group])

        projects.id_not_in(projects.self_and_ancestors_active.select(:id)).pluck_primary_key
      end
      strong_memoize_attr :inactive_project_ids

      override :filter_report_results
      def filter_report_results(collection)
        collection = super(collection)
        by_activity_per_group(collection)
      end

      def by_activity_per_group(items)
        params[:group_activity].present? ? items.activity_per_group : items
      end

      override :query_allowed?
      def query_allowed?
        return super unless params[:group]

        can?(current_user, :read_group_build_report_results, params[:group])
      end
    end
  end
end
