# frozen_string_literal: true

module Ai
  module Governance
    # The cascading settings under Enable AI Governance. Each one only takes effect
    # while `ai_governance_enabled` is also on.
    module SubSettings
      SETTINGS = %i[
        ai_governance_dap_dashboard_enabled
        ai_governance_external_agents_dashboard_enabled
        ai_governance_mcp_auditing_enabled
      ].freeze

      LOCKS = SETTINGS.map { |setting| :"lock_#{setting}" }.freeze

      SETTINGS_WITH_LOCKS = SETTINGS.zip(LOCKS).flatten.freeze
    end
  end
end
