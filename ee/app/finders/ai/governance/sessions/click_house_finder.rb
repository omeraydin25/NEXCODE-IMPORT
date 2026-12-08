# frozen_string_literal: true

module Ai
  module Governance
    module Sessions
      class ClickHouseFinder
        # rubocop:disable CodeReuse/ActiveRecord -- Not ActiveRecord but ClickHouse query builder
        TABLE_NAME = 'siphon_ai_governance_sessions'

        COLUMNS = %i[
          id namespace_id project_id user_id workflow_id created_at updated_at session_started_at
          session_finished_at source status external_xid agent_type flow_type trigger_event_type traversal_path
        ].freeze

        # Must match the table's primary key: (traversal_path, session_started_at, id).
        GROUP_BY_COLUMNS = %i[traversal_path session_started_at id].freeze

        VERSION_COLUMN = :_siphon_replicated_at
        DELETED_COLUMN = :_siphon_deleted

        INTERNAL_SOURCES = %w[gitlab_duo].freeze

        TOOL_CALL_KEYS_CTE = :tool_call_session_keys
        TOOL_RISK_KEYS_CTE = :tool_risk_session_keys

        GLAB_SOURCE = ::Ai::Governance::ToolRisk::GLAB_SOURCE
        # The Agents by type card counts a session with no agent or flow type under this name too.
        FALLBACK_NAME = ::Ai::Governance::Session::DISTRIBUTION_FALLBACK_NAME

        # One key per kind an event can carry, so both IN clauses below read the same set. A Duo
        # session's events key on its workflow, an external agent's on the session id.
        TOOL_CALL_SESSION_KEY_SQL = <<~SQL.squish
          arrayJoin(arrayFilter(key -> key.2 != 0, [
            tuple('workflow', toInt64(workflow_id)),
            tuple('session', toInt64(ai_governance_session_id))
          ]))
        SQL

        # @param current_user [User]
        # @param namespace [Namespace] group, or the project namespace for a project-scoped listing
        # @param params [Hash] same filters as Ai::Governance::SessionsFinder, plus tool_name, tool_risk and
        #   tool_called_after, which only this finder supports
        def initialize(current_user:, namespace:, params: {})
          @current_user = current_user
          @namespace = namespace
          @params = params
        end

        # Returns sessions in the namespace and its descendants, newest first.
        #
        # @return [ClickHouse::Client::QueryBuilder]
        def execute
          return empty_query unless allowed?

          project_paths = resolve_project_paths
          return empty_query if project_paths[:no_results]

          query = build_base_query(project_paths)
          query = filter_by_agent_class(query)
          query = filter_by_agent_type(query)
          query = filter_by_flow_type(query)
          query = filter_by_trigger_event_type(query)
          query = filter_by_user(query)
          query = filter_by_tool_name(query, project_paths)
          query = filter_by_tool_risk(query, project_paths)
          query
            .order(:session_started_at, :desc)
            .order(:id, :desc)
        end

        private

        attr_reader :current_user, :namespace, :params

        def allowed?
          Ability.allowed?(current_user, :read_agent_artifacts, namespace)
        end

        # ReplacingMergeTree keeps older versions of a row until a background merge runs, so the inner
        # query picks the latest version of each row with argMax. Conditions on primary key columns go
        # in the inner query so ClickHouse can skip granules before deduplicating.
        def build_base_query(project_paths)
          builder = ClickHouse::Client::QueryBuilder.new(TABLE_NAME)

          inner_query = builder
            .select(*inner_projections(builder))
            .where(starts_with(builder, namespace.traversal_path(with_organization: true)))
            .group(*GROUP_BY_COLUMNS)

          inner_query = inner_query.where(starts_with(builder, project_paths[:inclusion])) if project_paths[:inclusion]

          if project_paths[:exclusion]
            inner_query = inner_query.where(
              Arel::Nodes::NamedFunction.new('not', [starts_with(builder, project_paths[:exclusion])])
            )
          end

          inner_query = inner_query.where(id: params[:id]) if params[:id].present?
          inner_query = filter_by_session_started_at(inner_query)

          ClickHouse::Client::QueryBuilder
            .new(TABLE_NAME)
            .select(*COLUMNS)
            .from(inner_query, TABLE_NAME)
            .where(DELETED_COLUMN => false)
        end

        def inner_projections(builder)
          projections = COLUMNS.map do |column|
            next builder.table[column] if GROUP_BY_COLUMNS.include?(column)

            arg_max(builder, column)
          end

          projections << arg_max(builder, DELETED_COLUMN)
        end

        def arg_max(builder, column)
          Arel::Nodes::NamedFunction.new('argMax', [builder.table[column], builder.table[VERSION_COLUMN]])
            .as(column.to_s)
        end

        def starts_with(builder, prefix, column: :traversal_path)
          Arel::Nodes::NamedFunction.new('startsWith', [builder.table[column], Arel::Nodes.build_quoted(prefix)])
        end

        # An unresolvable inclusion path matches nothing; an unresolvable exclusion path excludes nothing.
        def resolve_project_paths
          inclusion_path = params[:project_path]
          exclusion_path = not_param(:project_path)

          paths = [inclusion_path, exclusion_path].compact
          return { inclusion: nil, exclusion: nil, no_results: false } if paths.empty?

          # `where_full_path_in` is case-insensitive, so key the lookup by downcased path.
          resolved = ::Project.where_full_path_in(paths).index_by { |project| project.full_path.downcase }

          included = resolved[inclusion_path&.downcase]
          return { inclusion: nil, exclusion: nil, no_results: true } if inclusion_path.present? && included.nil?

          {
            inclusion: included&.project_namespace&.traversal_path(with_organization: true),
            exclusion: resolved[exclusion_path&.downcase]&.project_namespace&.traversal_path(with_organization: true),
            no_results: false
          }
        end

        def empty_query
          # Siphon ids are always positive, so `id = 0` matches no rows.
          ClickHouse::Client::QueryBuilder.new(TABLE_NAME).where(id: 0)
        end

        def filter_by_agent_class(query)
          case params[:agent_class]
          when :internal_dap then query.where(source: source_values(INTERNAL_SOURCES))
          when :external then query.where(source: source_values(external_sources))
          else query
          end
        end

        # @param query [ClickHouse::Client::QueryBuilder]
        # @return [ClickHouse::Client::QueryBuilder]
        def filter_by_agent_type(query)
          return query if params[:agent_type].blank?

          if params[:agent_type] == FALLBACK_NAME
            return query.where(blank(query, :agent_type).or(query.table[:agent_type].eq(FALLBACK_NAME)))
          end

          query.where(agent_type: params[:agent_type])
        end

        # @param query [ClickHouse::Client::QueryBuilder]
        # @return [ClickHouse::Client::QueryBuilder]
        def filter_by_flow_type(query)
          if params[:flow_type] == FALLBACK_NAME
            query = query.where(blank(query, :flow_type).or(flow_type_matches(query, FALLBACK_NAME)))
          elsif params[:flow_type].present?
            query = query.where(flow_type_matches(query, params[:flow_type]))
          end

          if not_param(:flow_type).present?
            # flow_type is nullable, and `NOT (...)` would silently drop the NULL rows.
            query = query.where(
              query.table[:flow_type].eq(nil).or(flow_type_matches(query, not_param(:flow_type)).not)
            )
          end

          query
        end

        def blank(query, column)
          query.table[column].eq(nil).or(query.table[column].eq(''))
        end

        # Same matching as {Ai::Governance::Session.flow_type_matches}: `code_review` also matches `code_review/v1`.
        #
        # @param query [ClickHouse::Client::QueryBuilder]
        # @param flow_type [String]
        # @return [Arel::Nodes::Node]
        def flow_type_matches(query, flow_type)
          query.table[:flow_type].eq(flow_type).or(starts_with(query, "#{flow_type}/", column: :flow_type))
        end

        # `:none` matches a NULL column: a session with no recorded trigger event.
        #
        # @param query [ClickHouse::Client::QueryBuilder]
        # @return [ClickHouse::Client::QueryBuilder] query narrowed by the `trigger_event_type` and
        #   `not[trigger_event_type]` params
        def filter_by_trigger_event_type(query)
          column = query.table[:trigger_event_type]
          event_type = params[:trigger_event_type]
          not_event_type = not_param(:trigger_event_type)

          if event_type == :none
            query = query.where(column.eq(nil))
          elsif event_type.present?
            query = query.where(column.eq(trigger_event_type_value(event_type)))
          end

          if not_event_type == :none
            query = query.where(column.not_eq(nil))
          elsif not_event_type.present?
            # `trigger_event_type != X` would silently drop the NULL rows.
            query = query.where(column.eq(nil).or(column.not_eq(trigger_event_type_value(not_event_type))))
          end

          query
        end

        # @param event_type [Symbol, String] a key of Ai::FlowTrigger::EVENT_TYPES
        # @return [Integer] the value stored in the `trigger_event_type` column
        def trigger_event_type_value(event_type)
          ::Ai::FlowTrigger::EVENT_TYPES.fetch(event_type.to_sym)
        end

        def filter_by_session_started_at(query)
          if params[:session_started_after].present?
            query = query.where(query.table[:session_started_at].gteq(format_time(params[:session_started_after])))
          end

          if params[:session_started_before].present?
            query = query.where(query.table[:session_started_at].lteq(format_time(params[:session_started_before])))
          end

          query
        end

        def filter_by_user(query)
          query = query.where(user_id: params[:user_id]) if params[:user_id].present?
          query = query.where(query.table[:user_id].not_eq(not_param(:user_id))) if not_param(:user_id).present?
          query
        end

        # @note Matches the card's tool names, but the card counts a Duo session with an agent_type as external,
        #   so the agent split can differ.
        def filter_by_tool_name(query, project_paths)
          return query if params[:tool_name].blank?

          keys = ClickHouse::Client::QueryBuilder.new(TOOL_CALL_KEYS_CTE.to_s).select(:session_key).to_arel.ast

          query
            .with(tool_call_events(project_paths).as_cte(TOOL_CALL_KEYS_CTE))
            .where(
              Arel::Nodes::In.new(session_key('workflow', query.table[:workflow_id]), keys)
                .or(Arel::Nodes::In.new(session_key('session', query.table[:id]), keys))
            )
        end

        # @note A name's risk depends on the session: GitLab CLI uploads go by their agent's reviewed tool list,
        #   other calls by name. So a session matches only on calls tagged with its own kind.
        def filter_by_tool_risk(query, project_paths)
          return query if params[:tool_risk].blank?

          unclassified = params[:tool_risk] == :unclassified
          names = ::Ai::Governance::ToolRisk.new(namespace).recorded_names(params[:tool_risk])
          lists = [names[:named], *names[:by_agent].values]
          lists << [] if unclassified
          kinds = (1..lists.size).zip(lists).select { |_, list| unclassified || list.any? }
          return query.where(id: 0) if kinds.empty?

          events = tool_call_events(project_paths, (kinds.flat_map(&:last).uniq unless unclassified),
            kind: Arel.sql(call_kinds_sql(kinds, unclassified)).as('kind'))
          keys = ClickHouse::Client::QueryBuilder.new(TOOL_RISK_KEYS_CTE.to_s).select(:session_key, :kind).to_arel.ast
          kind = Arel.sql(session_kind_sql(names[:by_agent].keys, unclassified))

          query.with(events.as_cte(TOOL_RISK_KEYS_CTE)).where(
            Arel::Nodes::In.new(tuple(session_key('workflow', query.table[:workflow_id]), kind), keys)
              .or(Arel::Nodes::In.new(tuple(session_key('session', query.table[:id]), kind), keys))
          )
        end

        def call_kinds_sql(kinds, unclassified)
          matches = unclassified ? 'NOT has(l, tool_name)' : 'has(l, tool_name)'

          "arrayJoin(arrayFilter((k, l) -> #{matches}, #{quote(kinds.map(&:first))}, #{quote(kinds.map(&:last))}))"
        end

        def session_kind_sql(agent_types, unclassified)
          branches = agent_types.each_with_index.map do |agent_type, index|
            "agent_type = #{quote(agent_type)}, #{index + 2}"
          end

          "multiIf(#{["source != #{GLAB_SOURCE}, 1", *branches].join(', ')}, " \
            "#{unclassified ? agent_types.size + 2 : 0})"
        end

        def tuple(*nodes)
          Arel::Nodes::NamedFunction.new('tuple', nodes)
        end

        def quote(value)
          ClickHouse::Client::Quoting.quote(value)
        end

        # An external session has no workflow, and a NULL can't go into the tuple, so it becomes 0,
        # which the set never holds.
        def session_key(kind, column)
          key = Arel::Nodes::NamedFunction.new('ifNull', [column, Arel::Nodes.build_quoted(0)])

          Arel::Nodes::NamedFunction.new(
            'tuple', [Arel::Nodes.build_quoted(kind), Arel::Nodes::NamedFunction.new('toInt64', [key])]
          )
        end

        # @note Calls made before a project moved keep their old traversal_path and are left out, as on the
        #   project's own page.
        def tool_call_events(project_paths, names = tool_names, kind: nil)
          tool_name_sql = Arel.sql(::Ai::Governance::ClickHouseToolCallsService::TOOL_NAME_SQL)
          events = ClickHouse::Client::QueryBuilder.new(::AuditEvents::AiAuditEvent::CLICKHOUSE_TABLE_NAME)
          fields = [Arel.sql(TOOL_CALL_SESSION_KEY_SQL).as('session_key'), tool_name_sql.as('tool_name'), kind].compact
          events = events
            .select(*fields)
            .where(starts_with(events, project_paths[:inclusion] || namespace.traversal_path(with_organization: true)))
            .where(event_name: ::Ai::Governance::ToolCallsService::EVENTS)
            .where(named_call(tool_name_sql, names))

          lower_bound = tool_call_lower_bound
          events = events.where(events.table[:created_at].gteq(lower_bound)) if lower_bound
          return events unless params[:tool_called_after].present? && params[:session_started_before].present?

          # The cards' windows end before `to`.
          events.where(events.table[:created_at].lt(format_time(params[:session_started_before])))
        end

        def named_call(tool_name_sql, names)
          return Arel::Nodes::NotEqual.new(tool_name_sql, Arel::Nodes.build_quoted('')) unless names

          Arel::Nodes::In.new(tool_name_sql, names.map { |name| Arel::Nodes.build_quoted(name) })
        end

        # @note A tool call window is exact, as the cards count calls. A session start allows for clock skew,
        #   since event times come from the client. An id alone uses that session's start, which is NULL, and
        #   so matches nothing, when the id isn't in the namespace.
        def tool_call_lower_bound
          skew = ::Ai::Governance::Session::AUDIT_EVENTS_CLOCK_SKEW

          return format_time(params[:tool_called_after]) if params[:tool_called_after].present?
          return format_time(params[:session_started_after] - skew) if params[:session_started_after].present?
          return if params[:id].blank?

          sessions = ClickHouse::Client::QueryBuilder.new(TABLE_NAME)
          session_start = sessions
            .select(Arel::Nodes::NamedFunction.new('minOrNull', [sessions.table[:session_started_at]]))
            .where(starts_with(sessions, namespace.traversal_path(with_organization: true)))
            .where(id: params[:id])

          Arel::Nodes::Subtraction.new(
            Arel::Nodes::Grouping.new(session_start.to_arel.ast), Arel.sql("INTERVAL #{skew.to_i} SECOND")
          )
        end

        # The recorded names the Top tools card folds into the row.
        def tool_names
          @tool_names ||= begin
            root = namespace.root_ancestor

            ::Ai::ToolRules::GovernedMcpTools.for(root).recorded_names_for(
              params[:tool_name], first_party_tools: ::Ai::ToolRules::FirstPartyTools.for(root)
            )
          end
        end

        def external_sources
          ::Ai::Governance::Session.sources.keys - INTERNAL_SOURCES
        end

        def source_values(names)
          ::Ai::Governance::Session.sources.values_at(*names)
        end

        def format_time(time)
          time.utc.strftime('%Y-%m-%d %H:%M:%S')
        end

        def not_param(key)
          params.dig(:not, key)
        end
        # rubocop:enable CodeReuse/ActiveRecord
      end
    end
  end
end
