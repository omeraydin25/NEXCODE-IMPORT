# frozen_string_literal: true

module Projects
  class ProjectChangesAuditor < ::AuditEvents::BaseChangesAuditor
    CI_CD_COLUMNS = {
      public_builds: 'public pipelines',
      ci_config_path: 'CI/CD configuration file',
      build_allow_git_fetch: 'git fetch strategy for pipelines',
      build_timeout: 'job timeout',
      auto_cancel_pending_pipelines: 'auto-cancel redundant pipelines'
    }.freeze

    def execute
      audit_changes(:description, as: 'description', model: model,
        event_type: 'project_description_updated')
      audit_changes(
        :visibility_level,
        as: 'visibility_level',
        model: model,
        event_type: 'project_visibility_level_updated'
      )
      audit_changes(:path, as: 'path', model: model, event_type: 'project_path_updated')
      audit_changes(:name, as: 'name', model: model, event_type: 'project_name_updated')
      audit_changes(:namespace_id, as: 'namespace', model: model,
        event_type: 'project_namespace_updated')
      audit_changes(
        :repository_size_limit,
        as: 'repository_size_limit',
        model: model,
        event_type: 'project_repository_size_limit_updated'
      )
      audit_changes(
        :packages_enabled,
        as: 'packages_enabled',
        model: model,
        event_type: 'project_packages_enabled_updated'
      )

      audit_changes(
        :merge_requests_author_approval,
        as: 'prevent merge request approval from authors',
        model: model,
        event_type: 'project_merge_requests_author_approval_updated'
      )
      audit_changes(
        :merge_requests_disable_committers_approval,
        as: 'prevent merge request approval from committers',
        model: model,
        event_type: 'project_merge_requests_disable_committers_approval_updated'
      )
      audit_changes(
        :reset_approvals_on_push,
        as: 'require new approvals when new commits are added to an MR',
        model: model,
        event_type: 'project_reset_approvals_on_push_updated'
      )
      audit_changes(
        :disable_overriding_approvers_per_merge_request,
        as: 'prevent users from modifying MR approval rules in merge requests',
        model: model,
        event_type: 'project_disable_overriding_approvers_per_merge_request_updated'
      )
      audit_changes(
        :require_password_to_approve,
        as: 'require user password for approvals',
        model: model,
        event_type: 'project_require_password_to_approve_updated'
      )

      if should_audit?(:merge_requests_template)
        audit_changes(
          :merge_requests_template,
          as: 'merge_requests_template',
          model: model,
          event_type: 'project_merge_requests_template_updated'
        )
      end

      audit_changes(
        :resolve_outdated_diff_discussions,
        as: 'resolve_outdated_diff_discussions',
        model: model,
        event_type: 'project_resolve_outdated_diff_discussions_updated'
      )
      audit_changes(
        :printing_merge_request_link_enabled,
        as: 'printing_merge_request_link_enabled',
        model: model,
        event_type: 'project_printing_merge_request_link_enabled_updated'
      )
      audit_changes(
        :remove_source_branch_after_merge,
        as: 'remove_source_branch_after_merge',
        model: model,
        event_type: 'project_remove_source_branch_after_merge_updated'
      )
      audit_changes(
        :only_allow_merge_if_pipeline_succeeds,
        as: 'only_allow_merge_if_pipeline_succeeds',
        model: model,
        event_type: 'project_only_allow_merge_if_pipeline_succeeds_updated'
      )
      audit_changes(
        :only_allow_merge_if_all_discussions_are_resolved,
        as: 'only_allow_merge_if_all_discussions_are_resolved',
        model: model,
        event_type: 'project_only_allow_merge_if_all_discussions_are_resolved_updated'
      )

      if should_audit?(:suggestion_commit_message)
        audit_changes(
          :suggestion_commit_message,
          as: 'suggestion_commit_message',
          model: model,
          event_type: 'project_suggestion_commit_message_updated'
        )
      end

      audit_ci_cd_changes
      audit_merge_method
      audit_project_feature_changes
      audit_project_setting_changes
      audit_project_ci_cd_setting_changes
      audit_analytics_setting_changes
    end

    private

    def audit_ci_cd_changes
      CI_CD_COLUMNS.each do |column, as|
        next unless should_audit?(column)

        audit_changes(column, as: as, model: model, event_type: "project_#{column}_updated")
      end
    end

    def audit_merge_method
      return unless model.previous_changes.has_key?(:merge_requests_ff_only_enabled) ||
        model.previous_changes.has_key?(:merge_requests_rebase_enabled)

      merge_method_message = format(
        _("Changed merge method to %{merge_method}"),
        merge_method: model.human_merge_method
      )
      audit_context = {
        author: @current_user,
        scope: model,
        target: model,
        name: 'project_merge_method_updated',
        message: merge_method_message
      }
      ::Gitlab::Audit::Auditor.audit(audit_context)
    end

    def audit_analytics_setting_changes
      ::Analytics::ProjectAnalyticsChangesAuditor.new(@current_user, model.project_setting,
        model).execute
    end

    def audit_project_feature_changes
      Projects::ProjectFeatureChangesAuditor.new(@current_user, model.project_feature,
        model).execute
    end

    def audit_project_setting_changes
      Projects::ProjectSettingChangesAuditor.new(@current_user, model.project_setting,
        model).execute
    end

    def audit_project_ci_cd_setting_changes
      ::Ci::ProjectCiCdSettingChangesAuditor.new(@current_user, model.ci_cd_settings,
        model).execute
    end

    def attributes_from_auditable_model(column)
      case column
      when :name
        {
          from: "#{model.namespace.human_name} / #{model.previous_changes[column].first}",
          to: model.full_name
        }
      when :path
        {
          from: model.old_path_with_namespace.to_s,
          to: model.full_path
        }
      when :visibility_level
        {
          from: ::Gitlab::VisibilityLevel.level_name(model.previous_changes[column].first),
          to: ::Gitlab::VisibilityLevel.level_name(model.previous_changes[column].last)
        }
      when :namespace_id
        {
          from: model.old_path_with_namespace,
          to: model.full_path
        }
      when :merge_requests_author_approval
        {
          from: !model.previous_changes[column].first,
          to: !model.previous_changes[column].last
        }
      else
        {
          from: model.previous_changes[column].first,
          to: model.previous_changes[column].last
        }
      end.merge(target_details: model.full_path)
    end
  end
end
