# frozen_string_literal: true

module Gitlab
  module PolicyStore
    module Actions
      BLOCK = 'block'
      ASK_USER = 'ask_user'
      REQUIRE_APPROVAL = 'require_approval'
      SET_SETTING = 'set_setting'
      # Observes only, so it runs in every enforcement mode.
      LOG_AUDIT_TRAIL = 'log_audit_trail'

      ALL = [
        { id: BLOCK, name: 'Block' }.freeze,
        { id: REQUIRE_APPROVAL, name: 'Require approval' }.freeze,
        { id: SET_SETTING, name: 'Set project setting' }.freeze,
        { id: LOG_AUDIT_TRAIL, name: 'Log audit trail' }.freeze,
        { id: ASK_USER, name: 'Ask user' }.freeze
      ].freeze

      # The only actions the tool call trigger accepts.
      TOOL_CALL_TRIGGER_ACTIONS = [BLOCK, ASK_USER].freeze

      # The actions that write state back, which the conflict check bounds.
      WRITE_ACTIONS = [SET_SETTING].freeze
    end
  end
end
