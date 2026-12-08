# frozen_string_literal: true

module Gitlab
  module BackgroundMigration
    class BackfillAiGovernanceSettingsOnProjectSettings < BatchedMigrationJob
      cursor :project_id

      operation_name :backfill_ai_governance_settings_on_project_settings
      feature_category :ai_governance

      class ProjectSetting < ::ApplicationRecord
        self.table_name = 'project_settings'
      end

      # @note The conditions stay on the outer UPDATE so PostgreSQL rechecks them if the row changes mid-statement.
      def perform
        each_sub_batch do |sub_batch|
          ProjectSetting
            .where(project_id: sub_batch.select(:project_id))
            .where(<<~SQL.squish)
              (ai_audit_events_storage_enabled AND NOT ai_governance_enabled)
              OR ai_governance_dap_dashboard_enabled <> ai_audit_events_storage_enabled
              OR ai_governance_external_agents_dashboard_enabled <> ai_audit_events_storage_enabled
              OR ai_governance_mcp_auditing_enabled <> ai_audit_events_storage_enabled
            SQL
            .update_all(Arel.sql(<<~SQL.squish))
              ai_governance_enabled = ai_governance_enabled OR ai_audit_events_storage_enabled,
              ai_governance_dap_dashboard_enabled = ai_audit_events_storage_enabled,
              ai_governance_external_agents_dashboard_enabled = ai_audit_events_storage_enabled,
              ai_governance_mcp_auditing_enabled = ai_audit_events_storage_enabled
            SQL
        end
      end
    end
  end
end
