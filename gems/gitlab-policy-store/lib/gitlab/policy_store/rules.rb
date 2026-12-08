# frozen_string_literal: true

module Gitlab
  module PolicyStore
    module Rules
      CUSTOM = 'custom'
      SETTING_VALIDATION = 'setting_validation'
      AI_TOOL_CALL_CONTROL = 'ai_tool_call_control'

      ALL = [
        { id: CUSTOM, name: 'Custom' }.freeze,
        { id: 'calendar', name: 'Calendar' }.freeze,
        { id: 'environment', name: 'Environment' }.freeze,
        { id: SETTING_VALIDATION, name: 'Project setting validation' }.freeze,
        { id: AI_TOOL_CALL_CONTROL, name: 'AI tool call control' }.freeze
      ].freeze

      TOOL_CALL_TYPES = [AI_TOOL_CALL_CONTROL].freeze

      # The only rules the tool call trigger accepts, because the others read context it never builds.
      TOOL_CALL_TRIGGER_TYPES = [CUSTOM, *TOOL_CALL_TYPES].freeze
    end
  end
end
