# frozen_string_literal: true

module Ai
  module FoundationalItems
    # The foundational flows and agents a namespace has seen on its last save, and the ones that appeared since.
    class SeenReferences
      # @param namespace [Namespace]
      def initialize(namespace)
        @namespace = namespace
      end

      # @param available [Array<String>] the flows to check, by default every flow the namespace can use
      # @return [Array<String>] the flows in `available` that appeared since the namespace's last save
      def new_flow_references(available = available_flow_references)
        new_references(available, settings.seen_foundational_flow_references)
      end

      # @return [Array<String>] the agents the namespace can use that appeared since its last save
      def new_agent_references
        new_references(available_agent_references, settings.seen_foundational_agent_references)
      end

      # @note Marks what the namespace can use now as seen without saving. The namespace's next save persists it.
      # @param flows [Boolean] whether to mark the flows
      # @param agents [Boolean] whether to mark the agents
      # @return [void]
      def assign(flows:, agents:)
        return unless readiness_card_enabled?

        seen = {}
        seen[:seen_foundational_flow_references] = available_flow_references if flows
        seen[:seen_foundational_agent_references] = available_agent_references if agents

        settings.assign_attributes(seen) if seen.any?

        nil
      end

      private

      attr_reader :namespace

      def settings
        namespace.ai_settings
      end

      def available_flow_references
        ::Ai::Catalog::FoundationalFlow.available_for_group(namespace).map(&:foundational_flow_reference)
      end

      # @note Ultimate-only agents stay unseen without the license, so they show as new after an upgrade.
      def available_agent_references
        ::Ai::FoundationalChatAgent.except_duo_chat_agent
          .select { |agent| agent.licensed_for?(namespace) }
          .map(&:reference)
      end

      def new_references(available, seen)
        return [] if seen.blank? || !readiness_card_enabled?

        available - seen
      end

      def readiness_card_enabled?
        ::Feature.enabled?(:duo_group_agent_readiness_settings, namespace.root_ancestor)
      end
    end
  end
end
