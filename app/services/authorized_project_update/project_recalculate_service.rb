# frozen_string_literal: true

module AuthorizedProjectUpdate
  class ProjectRecalculateService
    # Service for refreshing all the authorizations to a particular project.
    def initialize(project)
      @project = project
    end

    def execute
      # The shared path refuses to run inside a transaction, which some synchronous callers hold.
      ActiveRecord.after_all_transactions_commit { write_logging_lock_timeout }

      ServiceResponse.success
    end

    private

    attr_reader :project

    # @return [void]
    # @note The change's database trigger queued its refresh with it, so the refresh queue writes the rows even if
    #   this write times out, and raising would only fail a caller whose work is already committed.
    def write_logging_lock_timeout
      write_through_shared_path
    rescue ActiveRecord::LockWaitTimeout => e
      Gitlab::AppJsonLogger.warn(
        event: 'project_authorizations_refresh_lock_timeout',
        Labkit::Fields::GL_PROJECT_ID.to_sym => project.id,
        Labkit::Fields::GL_USER_ID.to_sym => logged_user_id,
        'project_refresh.service': self.class.name,
        Labkit::Fields::ERROR_MESSAGE.to_sym => e.message
      )
    end

    def write_through_shared_path
      payload = Authz::ProjectAuthorizations::RecalculateProjectService.new(project.id).execute.payload

      log_refresh(payload[:requested], payload[:written])
    end

    # Compared with the requested counts, the written ones show when a write differed from what the refresh found.
    # A per-user refresh has no separate comparison, so it logs only what it wrote.
    def log_refresh(requested, written)
      counts = [written.rows_added, written.rows_deleted]
      counts += [requested.rows_added, requested.rows_deleted] if requested
      return if counts.all?(&:zero?)

      requested_counts = if requested
                           {
                             'project_refresh.requested_add_count': requested.rows_added,
                             'project_refresh.requested_remove_count': requested.rows_deleted
                           }
                         else
                           {}
                         end

      Gitlab::AppJsonLogger.info(
        event: 'project_authorizations_project_refresh',
        Labkit::Fields::GL_PROJECT_ID.to_sym => project.id,
        Labkit::Fields::GL_USER_ID.to_sym => logged_user_id,
        'project_refresh.service': self.class.name,
        **requested_counts,
        'project_refresh.rows_added_count': written.rows_added,
        'project_refresh.rows_deleted_count': written.rows_deleted
      )
    end

    def logged_user_id
      nil
    end
  end
end

AuthorizedProjectUpdate::ProjectRecalculateService.prepend_mod
