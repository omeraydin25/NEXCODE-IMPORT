# frozen_string_literal: true

class BackfillAiGovernanceSettingsOnApplicationSettings < Gitlab::Database::Migration[2.4]
  milestone '19.7'
  restrict_gitlab_migration gitlab_schema: :gitlab_main_cell_setting

  def up
    execute(<<~SQL)
      UPDATE application_settings
      SET ai_governance_enabled = ai_governance_enabled OR ai_audit_events_storage_enabled,
          ai_governance_dap_dashboard_enabled = ai_audit_events_storage_enabled,
          ai_governance_external_agents_dashboard_enabled = ai_audit_events_storage_enabled,
          ai_governance_mcp_auditing_enabled = ai_audit_events_storage_enabled
      WHERE (ai_audit_events_storage_enabled AND NOT ai_governance_enabled)
        OR ai_governance_dap_dashboard_enabled <> ai_audit_events_storage_enabled
        OR ai_governance_external_agents_dashboard_enabled <> ai_audit_events_storage_enabled
        OR ai_governance_mcp_auditing_enabled <> ai_audit_events_storage_enabled
    SQL
  end

  def down
    # no-op: the migration can't tell which values it set and which an admin set.
  end
end
