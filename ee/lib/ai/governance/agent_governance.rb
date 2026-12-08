# frozen_string_literal: true

module Ai
  module Governance
    module AgentGovernance
      # Whether AI Governance is on for a project, group, or namespace. Gates external agent
      # session capture and MCP tool call auditing.
      # A personal namespace on GitLab.com has no group to turn AI Governance on.
      #
      # @param container [Project, Group, Namespace] the container whose setting is read
      # @return [Boolean]
      def self.enabled_for?(container)
        return false if ::Gitlab::Saas.feature_available?(:gitlab_com_subscriptions) &&
          !container.root_ancestor.group_namespace?

        container.ai_governance_enabled
      end

      def self.session_gate_enabled?(container)
        ::Feature.enabled?(:ai_governance_session_gate, container.root_ancestor)
      end

      # @note The gate is on and the setting is off, so AI Governance data is hidden.
      # @param container [Project, Group, Namespace] the container whose setting is read
      # @return [Boolean]
      def self.gated_off?(container)
        session_gate_enabled?(container) && !enabled_for?(container)
      end

      # Whether to tell the user that governance is off for the project, rather than answer
      # with the usual 403. Only users who can read the project's governance setting are told, so it
      # is not visible to everyone who can see a public project. While ai_governance_session_gate
      # is off, sessions are gated on duo_external_agents_enabled instead, so nothing is reported.
      def self.report_disabled_to?(user, project)
        gated_off?(project) &&
          Ability.allowed?(user, :read_ai_agent_governance, project)
      end
    end
  end
end
