# frozen_string_literal: true

module EE
  module API
    module Mcp
      module Handlers
        module CallTool
          extend ActiveSupport::Concern
          extend ::Gitlab::Utils::Override

          prepended do
            include ::Gitlab::Utils::StrongMemoize
          end

          class SessionRefusedError < ::API::Mcp::Handlers::CallTool::ToolDeniedError
            def message
              format("Tool '%{tool_name}' is refused because its Duo session's workflow can't be resolved",
                tool_name: tool_name)
            end

            def result_text
              "#{tool_name} is refused because its Duo session's workflow can't be resolved."
            end
          end

          private

          override :failed_result
          def failed_result(result)
            return super unless result.is_a?(::Analytics::Orbit::CommandInterceptor::OrbitQuery)

            reason = result.response.error_reason
            ::Mcp::Tools::Base::Response.error('Orbit query failed', reason: reason) if reason
          end

          override :discard_result
          def discard_result(result)
            return super unless result.is_a?(::Analytics::Orbit::CommandInterceptor::OrbitQuery)

            body = result.response.body
            body.close if body.respond_to?(:close)
          end

          override :check_tool_governance!
          def check_tool_governance!(tool, tool_name, current_user, params)
            return unless ::Ai::ToolRules::McpGovernance.enabled_anywhere?

            readable = readable_containers(tool, current_user, params)
            containers = readable.select { |container| ::Ai::ToolRules::McpGovernance.governs?(container) }
            paying_groups = governed_paying_groups(readable, current_user)
            return if containers.empty? && paying_groups.empty?

            check_tool_rule!(containers, paying_groups, tool_name, current_user)
          end

          def readable_containers(tool, current_user, params)
            tool_governed_containers(tool, params).containers.select do |container|
              container_readable?(container, current_user)
            end
          end

          def governed_paying_groups(containers, current_user)
            # The paying group depends only on the top-level group, so look it up once per group.
            containers.uniq(&:root_ancestor)
              .filter_map { |container| ::Ai::ToolRules::PayingGroup.for(user: current_user, container: container) }
              .uniq.select { |group| ::Ai::ToolRules::McpGovernance.governs?(group) }
          end

          def container_readable?(container, current_user)
            ability = container.is_a?(::Project) ? :read_project : :read_group

            ::Ability.allowed?(current_user, ability, container)
          end

          # Paying groups apply without their projects: the call doesn't target them.
          def check_tool_rule!(containers, paying_groups, tool_name, current_user)
            surface = governance_surface(current_user)
            canonical = canonical_tool_name(tool_name)
            governance = [
              ::Ai::ToolRules::McpGovernance.new(containers, surface: surface),
              ::Ai::ToolRules::McpGovernance.new(paying_groups, include_projects: false, surface: surface)
            ].find { |candidate| candidate.permission_for(canonical) == ::Ai::ToolRules::Permissions::DENY }
            return unless governance

            raise SessionRefusedError, tool_name if ::Ai::ToolRules::GovernanceSurface.refused?(surface)

            raise ::API::Mcp::Handlers::CallTool::ToolDeniedError.new(
              tool_name, readable_denier(governance.denied_by(canonical), current_user)
            )
          end

          def governance_surface(current_user)
            ::Ai::ToolRules::McpCallerSurface.for(context&.access_token, current_user)
          end

          def readable_denier(container, current_user)
            return unless container && container_readable?(container, current_user)

            container.full_path
          end

          def canonical_tool_name(tool_name)
            manager.resolve_alias(tool_name)
          end

          # Memoized by the start event, which runs before the tool: aggregated tools reassign
          # params[:arguments] to the shape they dispatch, so a later read would see that instead.
          def arguments_as_sent(params)
            strong_memoize(:arguments_as_sent) { params.to_h.with_indifferent_access[:arguments] || {} }
          end

          def tool_governed_containers(tool, params)
            strong_memoize(:tool_governed_containers) do
              tool.governed_containers(arguments_as_sent(params))
            end
          end

          override :track_start_event
          def track_start_event(tool_name, request_id, current_user, tool: nil, params: nil)
            arguments_as_sent(params)

            super
          end

          # rubocop:disable Metrics/ParameterLists -- mirrors the CE signature it overrides
          override :track_finish_event
          def track_finish_event(
            tool_name, request_id, current_user, success:, tool: nil, error: nil, params: nil,
            duration_s: nil, dispatch: nil
          )
            # rubocop:enable Metrics/ParameterLists
            super

            failure_reason = error && tool_status(error)

            # Every call is an invocation, so a blocked one still counts in "tools invoked".
            # A failure adds a second event.
            capture_audit_events(
              success ? %i[tool_invoked] : %i[tool_invoked tool_failed],
              tool_name, current_user, tool: tool, params: params, error: error, duration_s: duration_s,
              dispatched_tool_name: dispatch&.dig(:tool_name), failure_reason: failure_reason
            )
          end

          def capture_audit_events(kinds, tool_name, current_user, tool:, params:, **extra)
            # Checked first against the scope logging already resolved, so with the flag off a call
            # pays for none of the membership and default namespace lookups below.
            return unless ::Feature.enabled?(:mcp_session_audit_events, tool_call_namespace(tool, params, current_user))

            container = audit_session_container(current_user, tool, params)
            # Checked again against where the event goes, since a non-member's call falls back to their own namespace.
            return unless ::Feature.enabled?(:mcp_session_audit_events, container&.root_ancestor)
            # MCP audit capture, both storage and streaming, is part of AI Governance, which is off by default,
            # so this is checked before audit_session writes the row.
            return unless container && ::Ai::Governance::AgentGovernance.enabled_for?(container)

            session = audit_session(current_user, container)
            return unless session

            # Storage is opt-in per namespace and streaming per organization. With both off the
            # worker only discards the batch, so it is not enqueued to wait in Redis.
            return unless stored_or_streamed?(container)

            arguments = filter_parameters(arguments_as_sent(params))

            # One job for both events of a failed call.
            events = kinds.map do |kind|
              ::Mcp::Audit::CaptureEventService.new(
                current_user: current_user,
                session: session,
                kind: kind,
                tool_name: tool_name,
                arguments: arguments,
                **extra
              ).job_attributes
            end

            ::Ai::DuoWorkflows::ProcessAuditEventsWorker.perform_async(events)
          rescue StandardError => e
            ::Gitlab::ErrorTracking.track_exception(e, mcp_tool: tool_name)
          end

          def audit_session(current_user, container)
            ::Mcp::Audit::ResolveSessionService.new(current_user: current_user, container: container).execute
          end

          # Mirrors Ai::DuoWorkflows::IngestAuditEventsService#stored_or_streamed?: both paths feed
          # ProcessAuditEventsWorker, so they must skip on the same conditions.
          def stored_or_streamed?(container)
            ::AuditEvents::AiAuditEvents::Settings.storage_enabled?(container) ||
              ::AuditEvents::AiAuditEvents::Settings.streaming_enabled?(container.organization)
          end

          # Membership, not readability: a public project is readable by any signed-in user, so a
          # read check would put a non-member's identity and arguments into the owner's audit stream.
          def audit_session_container(current_user, tool, params)
            scope = tracking_scope(tool, params, current_user)

            project = scope[:project]
            return project if project && member_of?(current_user, project.team)

            namespace = scope[:namespace]
            return namespace if namespace && member_of?(current_user, namespace)

            current_user.user_preference.duo_default_namespace_with_fallback || current_user.namespace
          end

          # Instance admins and organization owners count as OWNER in both sources, so their calls
          # stay scoped to the resource rather than collapsing onto their own namespace. Neither is
          # an outsider: both already administer the resource.
          def member_of?(current_user, source)
            source.max_member_access_for_user(current_user) >= ::Gitlab::Access::GUEST
          end

          override :tool_call_namespace
          def tool_call_namespace(tool, params, current_user)
            scope = tracking_scope(tool, params, current_user)
            (scope[:project] || scope[:namespace])&.root_ancestor
          end

          override :tracking_scope
          def tracking_scope(tool, params, current_user)
            strong_memoize(:tracking_scope) do
              containers = tracking_containers(tool, params, current_user)

              {
                project: containers.find { |container| container.is_a?(::Project) },
                namespace: containers.find { |container| container.is_a?(::Group) }
              }.compact
            end
          end

          def tracking_containers(tool, params, current_user)
            return [] unless tool

            containers = tool.declared_containers(arguments_as_sent(params)).containers
            return containers unless ::Feature.enabled?(:mcp_tool_call_readable_attribution, current_user)

            # Attribution reaches logs and usage events, so a container the caller cannot read is dropped.
            containers.select { |container| container_readable?(container, current_user) }
          rescue ArgumentError
            []
          rescue StandardError => e
            ::Gitlab::ErrorTracking.track_exception(e, mcp_tool: params[:name])
            []
          end
        end
      end
    end
  end
end
