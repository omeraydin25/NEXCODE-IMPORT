# frozen_string_literal: true

module Ai
  module DuoWorkflows
    module MessageKind
      PROMPT = 'prompt'
      RESPONSE = 'response'
      STEP = 'step'
      TOOL = 'tool'
      UNKNOWN = 'unknown'

      RESPONSE_TYPES = %w[agent request].freeze
      RESPONSE_TOOL_NAMES = %w[clarification_question].freeze
      STEP_TYPES = %w[system workflow_end].freeze
      STEP_SUB_TYPES = %w[delegation delegation_returns start_flow].freeze
      STEP_TOOL_NAMES = %w[delegate_task].freeze

      class << self
        def of(message)
          case message.message_type
          when 'user' then PROMPT
          when *RESPONSE_TYPES then RESPONSE
          when 'tool' then tool_kind(message)
          when *STEP_TYPES then STEP
          else UNKNOWN
          end
        end

        def matches?(message, kinds)
          kinds.blank? || kinds.include?(of(message))
        end

        private

        def tool_kind(message)
          return STEP if STEP_SUB_TYPES.include?(message.message_sub_type)

          tool_name = tool_name_of(message)
          return nameless_tool_kind(message) if tool_name.blank?
          return RESPONSE if RESPONSE_TOOL_NAMES.include?(tool_name)
          return STEP if STEP_TOOL_NAMES.include?(tool_name)

          TOOL
        end

        def nameless_tool_kind(message)
          message.status == 'failure' ? TOOL : PROMPT
        end

        def tool_name_of(message)
          tool_info = message.tool_info
          tool_info['name'] if tool_info.is_a?(Hash)
        end
      end
    end
  end
end
