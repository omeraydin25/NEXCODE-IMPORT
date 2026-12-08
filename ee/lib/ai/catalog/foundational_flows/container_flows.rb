# frozen_string_literal: true

module Ai
  module Catalog
    module FoundationalFlows
      # Foundational flow settings of a Project or a Namespace.
      class ContainerFlows
        def initialize(container)
          @container = container
        end

        def available?
          !!container.duo_foundational_flows_enabled &&
            ::Gitlab::Llm::StageCheck.available?(container, :foundational_flows)
        end

        def references
          return [] unless container.duo_foundational_flows_enabled

          ::Ai::Catalog::Item
            .with_ids(container.enabled_flow_catalog_item_ids)
            .pluck(:foundational_flow_reference) # rubocop:disable CodeReuse/ActiveRecord -- moved from EE::Project, one column
            .compact
        end

        private

        attr_reader :container
      end
    end
  end
end
