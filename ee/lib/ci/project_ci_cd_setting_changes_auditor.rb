# frozen_string_literal: true

module Ci
  class ProjectCiCdSettingChangesAuditor < ::AuditEvents::BaseChangesAuditor
    SECURITY_COLUMNS = {
      pipeline_variables_minimum_override_role: 'minimum role to use pipeline variables',
      allow_fork_pipelines_to_run_in_parent_project: 'run pipelines for forks in the parent project',
      push_repository_for_job_token_allowed: 'allow job tokens to push to the repository',
      id_token_sub_claim_components: 'ID token sub claim components',
      delete_pipelines_in_seconds: 'automatic pipeline cleanup'
    }.freeze

    def initialize(current_user, ci_cd_settings, project)
      @project = project

      super(current_user, ci_cd_settings)
    end

    def execute
      return if model.blank?

      if should_audit?(:merge_pipelines_enabled)
        audit_changes(
          :merge_pipelines_enabled,
          as: 'merge_pipelines_enabled',
          entity: @project,
          model: model,
          event_type: 'project_cicd_merge_pipelines_enabled_updated'
        )
      end

      if should_audit?(:merge_trains_enabled)
        audit_changes(
          :merge_trains_enabled,
          as: 'merge_trains_enabled',
          entity: @project,
          model: model,
          event_type: 'project_cicd_merge_trains_enabled_updated'
        )
      end

      audit_security_setting_changes

      nil
    end

    def attributes_from_auditable_model(column)
      {
        from: model.previous_changes[column].first,
        to: model.previous_changes[column].last,
        target_details: @project.full_path
      }
    end

    private

    def audit_security_setting_changes
      SECURITY_COLUMNS.each do |column, as|
        next unless should_audit?(column)

        audit_changes(column, as: as, entity: @project, model: model, event_type: "project_cicd_#{column}_updated")
      end
    end
  end
end
