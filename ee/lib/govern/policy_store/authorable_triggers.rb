# frozen_string_literal: true

module Govern
  module PolicyStore
    # The triggers a container may author policies on. Tool call policies stay
    # out until ai_agent_tool_call_policies is on, since only then are they evaluated.
    module AuthorableTriggers
      TOOL_CALL = ::Gitlab::PolicyStore::Triggers::AI_AGENT_TOOL_CALL_REQUESTED

      def self.for(container)
        return ::Gitlab::PolicyStore::Triggers::ALL if tool_call_enabled?(container)

        ::Gitlab::PolicyStore::Triggers::ALL.reject { |trigger| trigger[:id] == TOOL_CALL }
      end

      # @note Matches the evaluation endpoint, which checks the project's root ancestor.
      #   An organization policy applies to every root group, so it needs the flag on for all of them.
      def self.tool_call_enabled?(container)
        actor = container.is_a?(::Organizations::Organization) ? :instance : container.root_ancestor

        ::Feature.enabled?(:ai_agent_tool_call_policies, actor)
      end
    end
  end
end
