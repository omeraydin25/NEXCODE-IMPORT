# frozen_string_literal: true

module Gitlab
  module BackgroundMigration
    class BackfillAiGovernanceSettingsOnNamespaceSettings < BatchedMigrationJob
      cursor :namespace_id

      operation_name :backfill_ai_governance_settings_on_namespace_settings
      feature_category :ai_governance

      class NamespaceSetting < ::ApplicationRecord
        self.table_name = 'namespace_settings'
      end

      # @note The conditions stay on the outer UPDATE so PostgreSQL rechecks them if the row changes mid-statement.
      def perform
        each_sub_batch do |sub_batch|
          NamespaceSetting
            .where(namespace_id: sub_batch.select(:namespace_id))
            .where.not(ai_audit_events_storage_enabled: nil)
            .where(<<~SQL.squish)
              (ai_audit_events_storage_enabled AND ai_governance_enabled IS NOT TRUE)
              OR ai_governance_dap_dashboard_enabled IS DISTINCT FROM ai_audit_events_storage_enabled
              OR ai_governance_external_agents_dashboard_enabled IS DISTINCT FROM ai_audit_events_storage_enabled
              OR ai_governance_mcp_auditing_enabled IS DISTINCT FROM ai_audit_events_storage_enabled
            SQL
            .update_all(Arel.sql(<<~SQL.squish))
              ai_governance_enabled = CASE WHEN ai_audit_events_storage_enabled THEN TRUE ELSE ai_governance_enabled END,
              ai_governance_dap_dashboard_enabled = ai_audit_events_storage_enabled,
              ai_governance_external_agents_dashboard_enabled = ai_audit_events_storage_enabled,
              ai_governance_mcp_auditing_enabled = ai_audit_events_storage_enabled
            SQL
        end
      end
    end
  end
end
