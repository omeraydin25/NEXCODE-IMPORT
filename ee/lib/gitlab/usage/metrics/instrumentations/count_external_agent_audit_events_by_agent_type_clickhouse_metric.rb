# frozen_string_literal: true

module Gitlab
  module Usage
    module Metrics
      module Instrumentations
        # glab sends events again after a timeout or when syncs overlap. ReplacingMergeTree only drops the copies
        # when it merges parts, so the events are counted by distinct id.
        #
        # A session that moved has a tombstone under its old sort key, and a Siphon correction tombstone holds only
        # the key columns, so each session's live row is taken first.
        class CountExternalAgentAuditEventsByAgentTypeClickhouseMetric < GenericMetric
          include AiAuditEvents::Clickhouse
          include AiAuditEvents::ByAgentType

          DUO_SOURCE = ::Ai::Governance::Session.sources.fetch(:gitlab_duo)

          private

          def disabled_value
            empty_counts
          end

          def clickhouse_value
            query = ::ClickHouse::Client::Query.new(raw_query: <<~SQL, placeholders: { agent_types: agent_types })
              SELECT sessions.agent_type AS agent_type, uniqExact(events.id) AS c
              FROM (SELECT id, ai_governance_session_id FROM ai_audit_events#{time_constraint}) AS events
              INNER JOIN (
                SELECT id, source, agent_type, deleted
                FROM (
                  SELECT
                    id,
                    argMax(source, _siphon_replicated_at) AS source,
                    argMax(agent_type, _siphon_replicated_at) AS agent_type,
                    argMax(_siphon_deleted, _siphon_replicated_at) AS deleted
                  FROM siphon_ai_governance_sessions
                  GROUP BY traversal_path, session_started_at, id
                )
                ORDER BY id, deleted
                LIMIT 1 BY id
              ) AS sessions ON sessions.id = toInt64(events.ai_governance_session_id)
              WHERE sessions.deleted = false
                AND sessions.source != #{DUO_SOURCE}
                AND sessions.agent_type IN {agent_types:Array(String)}
              GROUP BY agent_type
            SQL

            rows = ::ClickHouse::Client.select(query, :main)
            empty_counts.merge(rows.to_h { |row| [row['agent_type'], row['c'].to_i] })
          end
        end
      end
    end
  end
end
