# frozen_string_literal: true

module Ai
  module DuoWorkflows
    # A foundational flow's workflow token must name the flow Rails resolved, or the executor could run
    # any registered flow under it. Other definitions (custom flows, chat agents without a flow version,
    # legacy definitions) are unbound by design.
    module FoundationalFlowBinding
      UNBOUND_ERROR = 'Could not resolve the flow configuration for this foundational flow'

      def self.mint_allowed?(workflow_definition, flow_config_id, workflow_id: nil)
        return true if flow_config_id.present? || !foundational?(workflow_definition)

        ::Gitlab::AppLogger.warn(
          Labkit::Fields::LOG_MESSAGE => 'Foundational flow resolved no flow_config_id',
          Labkit::Fields::DUO_WORKFLOW_DEFINITION => workflow_definition,
          Labkit::Fields::DUO_WORKFLOW_ID => workflow_id
        )

        false
      end

      def self.foundational?(workflow_definition)
        return false if workflow_definition.blank?

        # rubocop:disable Gitlab/Ai/AvoidFoundationalFlowStringLookup -- dynamic, session-provided reference
        flow = ::Ai::Catalog::FoundationalFlow.find_by_reference(workflow_definition)
        # rubocop:enable Gitlab/Ai/AvoidFoundationalFlowStringLookup

        flow.present? || ::Ai::Catalog::Item.with_foundational_flow_reference(workflow_definition).exists?
      end
    end
  end
end
