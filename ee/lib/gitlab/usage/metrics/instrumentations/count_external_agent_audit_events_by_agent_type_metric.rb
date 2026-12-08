# frozen_string_literal: true

module Gitlab
  module Usage
    module Metrics
      module Instrumentations
        class CountExternalAgentAuditEventsByAgentTypeMetric < DatabaseMetric
          include AiAuditEvents::ByAgentType

          operation :count

          relation do
            ::AuditEvents::AiAuditEvent
              .joins('INNER JOIN ai_governance_sessions ' \
                'ON ai_governance_sessions.id = ai_audit_events.ai_governance_session_id')
              .where.not(ai_governance_sessions: { source: ::Ai::Governance::Session.sources.fetch(:gitlab_duo) })
              .where(ai_governance_sessions: { agent_type: ::Ai::ExternalAgents::AgentIdentity::AGENT_TYPES })
              .group('ai_governance_sessions.agent_type')
          end

          timestamp_column :created_at

          # Bounds from the whole table: through the join, MIN and MAX would walk past the Duo Agent Platform events.
          start { ::AuditEvents::AiAuditEvent.minimum(:id) }
          finish { ::AuditEvents::AiAuditEvent.maximum(:id) }

          def value
            grouped = super

            # `super` returns -1 when the count fails, for example on a statement timeout.
            grouped.is_a?(Hash) ? empty_counts.merge(grouped) : grouped
          end
        end
      end
    end
  end
end
