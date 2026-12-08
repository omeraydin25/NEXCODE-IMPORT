# frozen_string_literal: true

module ComplianceManagement
  module Projects
    module AiViolationDetectors
      # Flags a Delete-category tool that an agent ran without a person approving it.
      #
      # The decision uses what the Duo Workflow Service recorded on the call, not the tool rules
      # as they are when the job runs, so later rule changes cannot hide or invent a violation.
      class DeleteToolsRequireApprovalDetector < BaseDetector
        TOOL_INVOKED_EVENT = 'ai_tool_invoked'
        # A pre-approved tool configuration let the call run without asking. By product decision, the
        # other sources don't count: a person or session approval, or an automatic one (`auto_mode`,
        # `pretooluse_hook`), which this control does not cover yet.
        UNAPPROVED_SOURCE = 'preapproved_config'

        class << self
          # @note Built-in tools are classified statically, so only Delete-category ones and names
          #   outside the built-in catalog, such as MCP tools, cost a query or a job.
          def candidate?(audit_event)
            return false unless audit_event.event_name == TOOL_INVOKED_EVENT

            details = details_of(audit_event)
            tool_name = details['tool_name']
            return false unless details['approval_source'] == UNAPPROVED_SOURCE
            return false unless tool_name.is_a?(String) && tool_name.present?

            !built_in_non_delete_tool?(tool_name)
          end

          def details_keys
            %w[tool_name approval_source]
          end

          private

          # @note Built-in names take precedence over MCP aliases in ToolCallNames, so this matches
          #   what the detector decides for them.
          def built_in_non_delete_tool?(tool_name)
            registry = ::Ai::ToolRules::Registry

            registry.all_tool_names.include?(tool_name) && registry.action_type_for[tool_name] != :destroy
          end
        end

        private

        # @note Named and classified the way the Tool management tab and the control name tools, so
        #   a violation is raised for exactly the tools the control counts as Delete-category.
        def violation?
          resolved = ::Ai::Governance::ToolCallNames.new(project).resolve(details['tool_name'])

          resolved[:governed] && resolved[:action_type] == :destroy
        end
      end
    end
  end
end
