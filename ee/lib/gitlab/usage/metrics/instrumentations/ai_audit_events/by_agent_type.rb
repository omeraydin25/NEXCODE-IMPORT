# frozen_string_literal: true

module Gitlab
  module Usage
    module Metrics
      module Instrumentations
        module AiAuditEvents
          # Zero-filled so the PostgreSQL and ClickHouse variants report the same key set.
          module ByAgentType
            private

            def agent_types
              ::Ai::ExternalAgents::AgentIdentity::AGENT_TYPES
            end

            def empty_counts
              agent_types.index_with(0)
            end
          end
        end
      end
    end
  end
end
