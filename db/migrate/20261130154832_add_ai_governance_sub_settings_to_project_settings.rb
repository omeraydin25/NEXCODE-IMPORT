# frozen_string_literal: true

class AddAiGovernanceSubSettingsToProjectSettings < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  def change
    add_column :project_settings, :ai_governance_dap_dashboard_enabled, :boolean, default: false, null: false
    add_column :project_settings, :ai_governance_external_agents_dashboard_enabled, :boolean,
      default: false, null: false
    add_column :project_settings, :ai_governance_mcp_auditing_enabled, :boolean, default: false, null: false
  end
end
