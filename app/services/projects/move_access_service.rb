# frozen_string_literal: true

module Projects
  class MoveAccessService < BaseMoveRelationsService
    def execute(source_project, remove_remaining_elements: true)
      return unless super

      @project.with_transaction_returning_status do
        if @project.namespace != source_project.namespace
          @project.run_after_commit do
            source_project.namespace.refresh_project_authorizations
            namespace.refresh_project_authorizations
          end
        end

        ::Projects::MoveProjectMembersService.new(@project, @current_user)
          .execute(source_project, remove_remaining_elements: remove_remaining_elements)
        ::Projects::MoveProjectGroupLinksService.new(@project, @current_user)
          .execute(source_project, remove_remaining_elements: remove_remaining_elements)

        # Moving members and group links queues refresh events for both projects. Once the queue replaces the
        # projects Sidekiq refresh it rewrites their rows under the per-user lock. Until then they can be dropped.
        unless ::Authz::ProjectAuthorizations::RefreshEvent.replaces_sidekiq?(:projects)
          ::Projects::MoveProjectAuthorizationsService.new(@project, @current_user)
            .execute(source_project, remove_remaining_elements: remove_remaining_elements)
        end

        @project.save(touch: false)

        success
      end
    end
  end
end
