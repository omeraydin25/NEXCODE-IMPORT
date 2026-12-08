# frozen_string_literal: true

module Mcp
  module Tools
    module DuoWorkflows
      class ListDuoAgentsAndFlowsTool < Mcp::Tools::Base::GraphqlTool
        include Gitlab::Utils::StrongMemoize
        include Mcp::Tools::Concerns::ResourceFinder
        include Mcp::Tools::Concerns::UrlParser
        include Mcp::Tools::Concerns::CursorPagination

        PARENT_PARAMS = %i[url project_id].freeze
        DESCRIPTION_PREVIEW_LIMIT = 200
        AGENT_TYPE = ::Ai::Catalog::Item::AGENT_TYPE.to_s.freeze
        STARTABLE_TYPE = ::Ai::Catalog::Item::FLOW_TYPE.to_s.freeze
        DUO_CHAT_DEFINITIONS = ::Ai::FoundationalChatAgent.only_duo_chat_agent.map(&:workflow_definition).freeze
        SCHEDULED_EVENT_TYPE = 'scheduled'
        SECURITY_POLICY_EVENT_TYPE = 'security_policy'

        register_version VERSIONS[:v0_1_0], {
          graphql_operation: load_graphql('duo_workflows/list_duo_agents_and_flows.query.graphql'),
          operation_name: 'aiCatalogConfiguredItems'
        }

        def governed_containers
          [project]
        end

        def build_variables
          {
            projectId: project.to_global_id.to_s,
            itemTypes: item_types.map(&:upcase),
            includeChatAgents: include_chat_agents?,
            includeTriggers: include_triggers?,
            **resolve_pagination_direction
          }.compact
        end

        private

        def project
          provided = PARENT_PARAMS.select { |param| params[param].present? }
          raise ArgumentError, 'Provide exactly one of: url or project_id' unless provided.one?

          identifier = provided.first == :url ? parse_parent_url(params[:url])[:path] : params[:project_id]
          find_project!(identifier.to_s)
        end
        strong_memoize_attr :project

        def item_types
          params[:item_type].present? ? [params[:item_type]] : ListDuoAgentsAndFlowsService::ITEM_TYPES
        end

        # First page only: they are a fixed list, so a later page would repeat them.
        def include_chat_agents?
          item_types.include?(AGENT_TYPE) && params[:after].blank?
        end

        def include_triggers?
          params[:include_triggers] == true
        end

        def process_result(result)
          processed_result = super
          return processed_result if processed_result[:isError]

          connection = processed_result[:structuredContent]
          consumers = connection['nodes']
          page_info = connection['pageInfo']
          return ::Mcp::Tools::Base::Response.error('Operation returned no data') unless consumers && page_info

          data = {
            'items' => consumer_items(consumers) + chat_agent_items(result),
            'pageInfo' => page_info
          }
          formatted_content = [{ type: 'text', text: Gitlab::Json.dump(data) }]

          ::Mcp::Tools::Base::Response.success(formatted_content, data)
        end

        # @note Keeps disabled items when triggers are asked for, because a disabled flow is one reason
        #   a trigger did not run.
        def consumer_items(consumers)
          consumers.select { |consumer| consumer['item'].present? && (consumer['enabled'] || include_triggers?) }
            .map { |consumer| item_data(consumer) }
            .reject { |item| foundational_agent?(item) }
        end

        # aiFoundationalChatAgents is the canonical source, on every instance type.
        def foundational_agent?(item)
          item['type'] == AGENT_TYPE && item['foundational']
        end

        def chat_agent_items(result)
          nodes = result.dig('data', 'aiFoundationalChatAgents', 'nodes') || []

          nodes.map do |agent|
            data = {
              'name' => agent['name'],
              'description' => agent['description'].truncate(DESCRIPTION_PREVIEW_LIMIT),
              'type' => AGENT_TYPE,
              'foundational' => true,
              'workflow_definition' => agent['referenceWithVersion'],
              'can_start_session' => agent_startable?(agent),
              'ai_catalog_item_consumer_id' => nil
            }
            next data unless include_triggers?

            # A foundational chat agent is not configured in the project, so it has no triggers.
            data.merge('enabled' => true, 'triggers' => [])
          end
        end

        def agent_startable?(agent)
          definition = agent['referenceWithVersion']

          DUO_CHAT_DEFINITIONS.exclude?(definition) &&
            agent_licensed?(definition) &&
            agent_sessions_allowed?(definition)
        end

        def agent_licensed?(definition)
          foundational_agent = ::Ai::FoundationalChatAgent.with_workflow_definition(definition)

          foundational_agent.nil? || foundational_agent.licensed_for?(project.root_ancestor)
        end

        # As in web chat, the project's CI settings do not apply to an agent that starts on Workhorse.
        def agent_sessions_allowed?(definition)
          return agentic_chat_allowed? if ::Ai::FoundationalChatAgent.mcp_workhorse_session?(definition, current_user)

          agent_flow_bindable?(definition) && ci_sessions_allowed?
        end

        # The route refuses a CI start of an agent with no flow version, as its workflow token could not be bound.
        def agent_flow_bindable?(definition)
          ::Ai::FoundationalChatAgent.find_by_workflow_definition(definition)&.flow_version.present?
        end

        def agentic_chat_allowed?
          Ability.allowed?(current_user, :access_duo_agentic_chat, project)
        end
        strong_memoize_attr :agentic_chat_allowed?

        def ci_sessions_allowed?
          project.duo_remote_flows_enabled &&
            agentic_chat_allowed? &&
            Ability.allowed?(current_user, :duo_workflow, project)
        end
        strong_memoize_attr :ci_sessions_allowed?

        def item_data(consumer)
          item = consumer.fetch('item')
          consumer_id = GlobalID.parse(consumer.fetch('id')).model_id.to_i
          type = item.fetch('itemType').downcase
          startable = startable?(type, consumer)

          data = {
            'name' => item.fetch('name'),
            'description' => item.fetch('description').truncate(DESCRIPTION_PREVIEW_LIMIT),
            'type' => type,
            'foundational' => item['foundational'],
            'workflow_definition' => nil,
            'can_start_session' => startable,
            'ai_catalog_item_consumer_id' => (consumer_id if startable)
          }
          return data unless include_triggers?

          data.merge('enabled' => consumer['enabled'], 'triggers' => triggers_data(consumer))
        end

        def startable?(type, consumer)
          type == STARTABLE_TYPE && consumer['enabled'] && consumer.dig('userPermissions', 'executeAiCatalogItem')
        end

        # @note Returns nil when the caller or its token cannot read triggers. GraphQL drops unreadable
        #   triggers, so an empty list would look like a flow without any.
        def triggers_data(consumer)
          triggers = consumer['flowTriggers']
          return unless triggers && triggers_readable?

          triggers.map { |trigger| trigger_data(trigger) }
        end

        # @note Runs after the query, while `Current.granular_denied_permissions` still holds its denials.
        #   Inherited group triggers are also read through the project.
        def triggers_readable?
          Ability.allowed?(current_user, :read_ai_flow_trigger, project) &&
            Array(::Current.granular_denied_permissions).exclude?(:read_ai_flow_trigger)
        end
        strong_memoize_attr :triggers_readable?

        def trigger_data(trigger)
          event_types = event_type_names(trigger['eventTypes'])

          {
            'id' => GlobalID.parse(trigger.fetch('id')).model_id.to_i,
            'description' => trigger['description'],
            'event_types' => event_types,
            'kind' => trigger_kind(event_types),
            'active' => trigger['active'],
            'last_run' => last_run_data(trigger['lastRun'])
          }
        end

        def event_type_names(ids)
          Array(ids).filter_map { |id| ::Ai::FlowTrigger::EVENT_TYPES_BY_ID[id]&.to_s }
        end

        # @note Matches `Ai::FlowTriggersFinder#by_kind`, which puts a security_policy trigger in neither kind.
        def trigger_kind(event_types)
          return 'scheduled' if event_types.include?(SCHEDULED_EVENT_TYPE)
          return if event_types.include?(SECURITY_POLICY_EVENT_TYPE)

          'event'
        end

        def last_run_data(last_run)
          return unless last_run

          {
            'status' => last_run['status'].downcase,
            'started_at' => last_run['startedAt'],
            'finished_at' => last_run['finishedAt'],
            'error' => last_run['error']
          }
        end
      end
    end
  end
end
