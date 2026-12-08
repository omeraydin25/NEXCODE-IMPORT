# frozen_string_literal: true

module Resolvers
  module Ai
    module Governance
      # Shared resolution for AI governance sessions. The group resolver adds `project_path`;
      # the project resolver omits it because the parent object fixes the project.
      class BaseSessionsResolver < ::Resolvers::BaseResolver
        type ::Types::Ai::Governance::SessionType.connection_type, null: true

        # Every listing reads at most this span, so the ClickHouse dedup and the count never grow
        # with a namespace's whole history. A lookup by `id` matches one row and needs no window.
        MAX_WINDOW = 180.days

        argument :id, ::Types::GlobalIDType[::Ai::Governance::Session],
          required: false,
          description: 'Global ID of the session. No default time window applies when given.'

        argument :flow_type, GraphQL::Types::String,
          required: false,
          description: 'Filter by flow type. A flow type without a version, such as `code_review`, ' \
            'also matches its versions, such as `code_review/v1`. With ClickHouse, `unknown` also matches ' \
            'sessions with no flow type, as the Agents by type card counts them.'

        argument :agent_class, ::Types::Ai::Governance::AgentClassEnum,
          required: false,
          description: 'Filter sessions by agent class. Defaults to all agent classes.'

        argument :agent_type, GraphQL::Types::String,
          required: false,
          description: 'Filter to sessions run by the agent type, for example `claude-code`. With ClickHouse, ' \
            '`unknown` also matches sessions with no agent type, as the Agents by type card counts them.'

        argument :session_started_after, ::Types::TimeType,
          required: false,
          description: 'Return sessions started at or after the timestamp. Defaults to 180 days before ' \
            '`sessionStartedBefore`, or before now, and is moved up to that bound when it is earlier. ' \
            'With `toolName` or `toolRisk`, no `id`, and the `ai_governance_tool_risk_filter` feature flag enabled, ' \
            'applies to the tool calls instead, as the dashboard cards count them, so a session that started earlier ' \
            'matches when it called the tool at or after the timestamp.'

        argument :session_started_before, ::Types::TimeType,
          required: false,
          description: 'Return sessions started at or before the timestamp. Defaults to now. When ' \
            '`sessionStartedAfter` applies to the tool calls, also returns only calls made before the timestamp.'

        argument :triggered_by_user_id, ::Types::GlobalIDType[::User],
          required: false,
          description: 'Filter to sessions triggered by the user with the given global ID.'

        argument :tool_name, GraphQL::Types::String,
          required: false,
          validates: { length: { maximum: 255 }, allow_blank: false, allow_null: true },
          description: 'Filter to sessions that called the tool with the given name, as the tool calls card ' \
            'shows it. Requires ClickHouse. Maximum 255 characters.'

        argument :tool_risk, ::Types::Ai::Governance::ToolRiskEnum,
          required: false,
          experiment: { milestone: '19.7' },
          description: 'Filter to sessions that called a tool of the given risk, as the tool calls by risk card ' \
            'counts it. Requires ClickHouse. Returns an error when the `ai_governance_tool_risk_filter` ' \
            'feature flag is disabled.'

        argument :trigger_event_type, ::Types::Ai::Governance::SessionTriggerEventTypeEnum,
          required: false,
          description: 'Filter by the trigger event type that started the session. ' \
            '`NONE` returns sessions with no recorded trigger event.'

        argument :not, ::Types::Ai::Governance::SessionNegatedFilterInput,
          required: false,
          description: 'Negated filter conditions.'

        def resolve(**args)
          if args[:session_started_after] && args[:session_started_before] &&
              args[:session_started_after] > args[:session_started_before]
            raise Gitlab::Graphql::Errors::ArgumentError,
              'sessionStartedAfter must not be after sessionStartedBefore'
          end

          return ::Ai::Governance::Session.none unless feature_enabled?
          return ::Ai::Governance::Session.none if ::Ai::Governance::AgentGovernance.gated_off?(object)

          if args[:tool_risk].present? && !tool_call_window_enabled?
            raise Gitlab::Graphql::Errors::ArgumentError, 'Filtering by toolRisk is not available yet.'
          end

          raise_resource_not_available_error!(::Gitlab::ApplicationRateLimiter.throttled_error_message) if rate_limited?

          # SessionType#usage checks its flag against this group, the one the page pushes the flag for.
          context.scoped_set!(:ai_governance_root_namespace, object.root_ancestor)

          finder_args = { current_user: current_user, namespace: resolver_namespace, params: finder_params(args) }

          return ::Ai::Governance::Sessions::ClickHouseFinder.new(**finder_args).execute if click_house_enabled?

          reject_tool_filters!(args)
          finder = ::Ai::Governance::SessionsFinder.new(**finder_args)

          # The in-operator optimized relation hides its ordering inside a recursive CTE, so the
          # keyset connection would fall back to ordering by `id`. Offset pagination keeps the order.
          # SessionConnectionType counts with `count_relation` instead of the in-operator relation.
          offset_pagination(finder.execute).tap do |relation|
            relation.define_singleton_method(:count_relation) { finder.count_relation }
          end
        end

        private

        def finder_params(args)
          started_after = bounded_session_started_after(args)
          # The cards count tool calls by when they happened, so a tool filter's window bounds the calls,
          # and the session start keeps only the default window.
          by_tool_call = args[:id].blank? && (args[:tool_name].present? || args[:tool_risk].present?) &&
            tool_call_window_enabled?

          {
            id: args[:id]&.model_id&.to_i,
            flow_type: args[:flow_type],
            agent_class: args[:agent_class],
            agent_type: args[:agent_type],
            session_started_after: by_tool_call ? window_floor(args) : started_after,
            session_started_before: args[:session_started_before],
            tool_called_after: (started_after if by_tool_call),
            user_id: args[:triggered_by_user_id]&.model_id&.to_i,
            tool_name: args[:tool_name],
            tool_risk: args[:tool_risk],
            trigger_event_type: args[:trigger_event_type],
            not: prepare_not_args(args[:not])
          }.compact
        end

        def resolver_namespace
          raise NotImplementedError
        end

        # The floor starts from now at the latest, so a future `sessionStartedBefore` keeps recent sessions.
        #
        # @param args [Hash] resolver arguments
        # @return [Time, nil] start of the window, or the caller's value for an `id` lookup
        def bounded_session_started_after(args)
          return args[:session_started_after] if args[:id]

          [args[:session_started_after], window_floor(args)].compact.max
        end

        def window_floor(args)
          [args[:session_started_before], Time.current].compact.min - MAX_WINDOW
        end

        # The PostgreSQL finder has no tool call events to filter on, and it ignores params it has
        # no filter for, so an unguarded tool filter would return every session.
        def reject_tool_filters!(args)
          filter = { tool_name: 'toolName', tool_risk: 'toolRisk' }.find { |key, _| args[key].present? }&.last
          return unless filter

          raise Gitlab::Graphql::Errors::ArgumentError,
            "Filtering by #{filter} requires ClickHouse to be enabled for analytics."
        end

        # Renames the negated user global ID to the `user_id` column the finder filters on.
        def prepare_not_args(not_arg)
          not_arg&.to_h&.tap do |not_hash|
            triggered_by_user_id = not_hash.delete(:triggered_by_user_id)
            not_hash[:user_id] = triggered_by_user_id.model_id.to_i if triggered_by_user_id
          end
        end

        def feature_enabled?
          ::Feature.enabled?(:ai_governance_sessions_api, object.root_ancestor)
        end

        # Rollback switch for the toolRisk query and the tool call window, apart from the whole list.
        def tool_call_window_enabled?
          ::Feature.enabled?(:ai_governance_tool_risk_filter, object.root_ancestor, type: :wip)
        end

        # Counted per user and top-level namespace before any finder runs, so an over-limit call
        # costs no ClickHouse or PostgreSQL query.
        def rate_limited?
          return false unless ::Feature.enabled?(:ai_governance_rate_limits, object.root_ancestor)

          ::Gitlab::ApplicationRateLimiter.throttled?(
            :ai_governance_sessions_api, scope: { user: current_user, namespace: object.root_ancestor }
          )
        end

        def click_house_enabled?
          ::Gitlab::ClickHouse.globally_enabled_for_analytics?
        end
      end
    end
  end
end
