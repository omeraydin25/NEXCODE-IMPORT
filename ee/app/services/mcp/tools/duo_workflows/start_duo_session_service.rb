# frozen_string_literal: true

module Mcp
  module Tools
    module DuoWorkflows
      class StartDuoSessionService < Base::AggregatedService
        include Availability
        include Gitlab::Utils::Override
        include ::Mcp::Tools::Concerns::UrlParser
        include ::Mcp::Tools::Concerns::ResourceFinder

        UNDERLYING_TOOL = :create_duo_workflow
        FORWARDED_PARAMS = %i[project_id ai_catalog_item_consumer_id goal].freeze
        # `ambient` because a flow session runs in a CI pipeline, and `from_pipeline?` keys project
        # visibility and member read access off this value. Agents keep it too, as Slack does,
        # which keeps their sessions out of web chat history.
        FORCED_PARAMS = { start_workflow: true, environment: 'ambient' }.freeze
        RESOLVED_PARAMS = %i[workflow_definition ai_catalog_item_version_id].freeze
        ROUTE_PARAMS = (FORWARDED_PARAMS + RESOLVED_PARAMS + FORCED_PARAMS.keys).freeze

        PROJECT_PARAMS = %i[url project_id].freeze
        container_arguments record: { ai_catalog_item_consumer_id: ->(id) { container_from_item_consumer(id) } }

        FLOW_PARAMS = %i[flow flow_item_id ai_catalog_item_consumer_id agent].freeze
        DEFAULT_FLOW = ::Ai::Catalog::FoundationalFlow.developer_v1.foundational_flow_reference
        CUSTOM_AGENT_DEFINITION = 'chat'

        POLL_AFTER_SECONDS = GetDuoSessionTool::QUEUED_POLL_AFTER_SECONDS
        WORKHORSE_POLL_AFTER_SECONDS = GetDuoSessionTool::WORKHORSE_POLL_AFTER_SECONDS

        ERROR_GUIDANCE = {
          ::Ai::Catalog::BaseService::INSUFFICIENT_PERMISSIONS_MESSAGE => {
            guidance: 'You cannot run this flow in this project. That needs at least the Developer role on ' \
              'the project, and the flow must be available there: a flow can also be restricted by ' \
              'its version, by group settings, or by where it is used. No session was started.',
            reason: ::Mcp::Tools::Base::Response::Reason::UNAUTHORIZED
          },
          ::API::Helpers::DuoWorkflowHelpers::COMPOSITE_IDENTITY_SERVICE_ACCOUNT_MESSAGE => {
            guidance: 'The flow has no composite identity service account, which is required to start a session. ' \
              'Ask an owner of the top-level group to configure one for the flow in the AI Catalog. ' \
              'No session was started.',
            reason: ::Mcp::Tools::Base::Response::Reason::UNAUTHORIZED
          }
        }.freeze

        AGENT_ERROR_GUIDANCE = {
          ::API::Helpers::DuoWorkflowHelpers::COMPOSITE_IDENTITY_SERVICE_ACCOUNT_MESSAGE => {
            guidance: 'This group requires a composite identity service account to start a session, and ' \
              'foundational agents do not have one, so they cannot be started through the API here. ' \
              'No session was started.',
            reason: ::Mcp::Tools::Base::Response::Reason::UNAUTHORIZED
          }
        }.freeze

        register_version VERSIONS[:v0_1_0], {
          toolset: :duo_agent_platform,
          human_description: 'Start a GitLab Duo session that runs an agent or flow.',
          description: <<~DESC.strip,
            Start a GitLab Duo Agent Platform session that runs a GitLab flow, a flow from the
            AI Catalog, or one of the instance's foundational agents, and return its
            session id and URL. list_duo_agents_and_flows returns an agent's reference as its
            workflow_definition.

            The session runs asynchronously. Flows, and agents that need the repository, run in
            a CI job that takes minutes to start; other agents run without one and answer within
            seconds. Poll get_duo_session with the returned workflow_id after the returned
            poll_after_seconds to follow it, and answer it with send_duo_session_input when it
            asks for input.

            A session that runs in a CI job can push commits and open merge requests, so only
            call this when the user asked for the flow or agent to run.
          DESC
          annotations: {
            title: 'Start Duo session',
            readOnlyHint: false,
            destructiveHint: true,
            idempotentHint: false,
            openWorldHint: true
          },
          input_schema: {
            type: 'object',
            properties: {
              url: {
                type: 'string',
                description: 'GitLab URL of the project the flow runs in ' \
                  '(for example, https://gitlab.com/group/project). Do not use with project_id.'
              },
              project_id: {
                type: 'string',
                description: 'ID or full path of the project the flow runs in. Do not use with url.'
              },
              goal: {
                type: 'string',
                description: 'What the agent should do, in prose. This is the prompt the flow starts from. ' \
                  'Some GitLab flows take a URL instead: for fix_pipeline/v1, the URL of the failed pipeline, ' \
                  'and for code_review/v1, the URL of the merge request. The session then runs on the branch ' \
                  'of that pipeline or merge request, and fix_pipeline/v1 posts its suggested fix on the ' \
                  "pipeline's open merge request, or opens a new merge request if there is none."
              },
              flow: {
                type: 'string',
                description: 'Reference of a GitLab flow to run, for example developer/v1. ' \
                  'Do not use with flow_item_id, ai_catalog_item_consumer_id or agent.'
              },
              flow_item_id: {
                type: 'integer',
                description: 'AI Catalog item ID of a custom agent enabled in the project. Not supported for ' \
                  'custom flows: pass ai_catalog_item_consumer_id instead. Do not use with flow, ' \
                  'ai_catalog_item_consumer_id or agent.'
              },
              ai_catalog_item_consumer_id: {
                type: 'integer',
                description: 'ID of the AI Catalog item consumer that configures which flow to run. ' \
                  'Call list_duo_agents_and_flows to find it: catalog flows are configured per project, ' \
                  'so ask the user which flow to run if unsure. Do not use with flow, flow_item_id or agent.'
              },
              agent: {
                type: 'string',
                description: 'Reference of a foundational agent to run, for example analytics_agent/v1. ' \
                  'GitLab Duo itself cannot be started. Do not use with flow, flow_item_id or ' \
                  'ai_catalog_item_consumer_id.'
              }
            },
            required: %w[goal]
          }
        }

        override :tool_name
        def self.tool_name
          'start_duo_session'
        end

        def governed_containers(arguments)
          tool_governed_containers(arguments) do |args|
            [lookup_project(::Mcp::Tools::Concerns::UrlParser.unescape_and_scrub_uri(resolve_project_id(args).to_s))]
          end
        end

        protected

        override :perform_default
        def perform_default(arguments = {})
          response = super
          session_response(response, arguments).merge(response.slice(DISPATCH_KEY))
        end

        override :transform_arguments
        def transform_arguments(args)
          validate_exclusive_params!(args)

          args.slice(*FORWARDED_PARAMS)
            .merge(project_id: resolve_project_id(args))
            .merge(resolved_flow_params(args))
            .compact
            .merge(FORCED_PARAMS)
        end

        override :select_tool
        def select_tool(_args)
          tools.find { |tool| tool.name.to_sym == UNDERLYING_TOOL }
        end

        private

        def container_from_item_consumer(id)
          consumer = ::Ai::Catalog::ItemConsumer.find_by_id(id)
          # An inheritance record names the top-level group, which would govern every project in it.
          # project_id or url already names the project the session runs in.
          return if consumer.nil? || consumer.inheritance?

          consumer.project || consumer.group
        end

        def validate_exclusive_params!(args)
          unless PROJECT_PARAMS.count { |param| args[param].present? } == 1
            raise ArgumentError, 'Provide exactly one of: url or project_id'
          end

          return if FLOW_PARAMS.count { |param| args[param].present? } <= 1

          raise ArgumentError, 'Provide at most one of: flow, flow_item_id, ai_catalog_item_consumer_id or agent'
        end

        def resolve_project_id(args)
          return args[:project_id] if args[:project_id].present?

          parsed = parse_parent_url(args[:url])

          unless parsed[:type] == :project && parsed[:path].present?
            raise ArgumentError, "URL '#{args[:url]}' does not name a project"
          end

          parsed[:path]
        end

        def resolved_flow_params(args)
          return {} if args[:ai_catalog_item_consumer_id].present?
          return { workflow_definition: startable_definition!(args[:agent]) } if args[:agent].present?

          if args[:flow_item_id].present?
            item = catalog_item(args[:flow_item_id])
            return custom_agent_params(item, args) if custom_agent_session?(item)

            raise_flow_item_unsupported!
          end

          { workflow_definition: startable_definition!(args[:flow].presence || DEFAULT_FLOW) }
        end

        def startable_definition!(reference)
          return reference unless ListDuoAgentsAndFlowsTool::DUO_CHAT_DEFINITIONS.include?(reference)

          raise ArgumentError, 'GitLab Duo itself cannot be started as a session, pick another agent'
        end

        def custom_agent_session?(item)
          ::Ai::DuoWorkflows::Workflow.mcp_custom_agent_session?(item, current_user)
        end

        # Web chat runs the version the project pinned when it enabled the agent.
        def custom_agent_params(item, args)
          project = find_project!(resolve_project_id(args).to_s)
          consumer = ::Ai::Catalog::ItemConsumersFinder
            .new(current_user, params: { project_id: project.id, item_id: item.id })
            .execute.first
          version = consumer&.pinned_version
          raise ArgumentError, "AI Catalog agent '#{item.id}' is not enabled in this project" unless version

          { ai_catalog_item_version_id: version.id, workflow_definition: CUSTOM_AGENT_DEFINITION }
        end

        # A GitLab flow reaches its beta, tier and feature-flag gates through `flow`, so its
        # catalog item id is refused here rather than offering a second, ungated door.
        # A missing item is returned as nil and refused like a custom flow, so item IDs cannot be enumerated.
        def catalog_item(item_id)
          item = ::Ai::Catalog::Item.find_by_id(item_id)
          return item unless item&.foundational_flow?

          raise ArgumentError,
            "This is a GitLab flow, pass flow: '#{item.foundational_flow_reference}' instead of flow_item_id"
        end

        # The route refuses to start a bare item version in CI, as its workflow token could not be
        # bound to a flow. Also raised for a missing item, so the message must not tell them apart.
        def raise_flow_item_unsupported!
          raise ArgumentError, 'This item cannot be started by flow_item_id. For a custom flow, call ' \
            'list_duo_agents_and_flows and pass its ai_catalog_item_consumer_id. A custom agent ' \
            'can only start when it runs without a CI job'
        end

        def session_response(response, arguments)
          return error_response(response, arguments) if response[:isError]

          workflow = response[:structuredContent]
          return response unless workflow.is_a?(Hash)

          # The route reports no workload for a session it started on Workhorse.
          workhorse = workflow['workload'].nil?
          poll_after_seconds = workhorse ? WORKHORSE_POLL_AFTER_SECONDS : POLL_AFTER_SECONDS

          content = {
            'workflow_id' => workflow['id'],
            'status' => workflow['status'],
            'workload_id' => workflow.dig('workload', 'id'),
            'poll_after_seconds' => poll_after_seconds,
            'web_url' => workflow['web_url']
          }

          text = "Session #{workflow['id']} started. #{runs_in_text(workhorse)} Poll get_duo_session with " \
            "workflow_id=#{workflow['id']} in #{poll_after_seconds} seconds. View it at #{workflow['web_url']}"

          ::Mcp::Tools::Base::Response.success([{ type: 'text', text: text }], content)
        end

        def runs_in_text(workhorse)
          return 'It runs without a CI job.' if workhorse

          'It runs in a CI job, which can take a few minutes to start.'
        end

        def error_response(response, arguments)
          message = ::Mcp::Tools::Base::Response.error_message(response).to_s
          guidance_table = foundational_agent?(arguments) ? AGENT_ERROR_GUIDANCE : ERROR_GUIDANCE
          _, entry = guidance_table.find { |fragment, _| message.include?(fragment) }
          return response unless entry

          ::Mcp::Tools::Base::Response.error(
            entry.fetch(:guidance), response.dig(:structuredContent, :error),
            reason: entry.fetch(:reason)
          )
        end

        def foundational_agent?(arguments)
          ::Ai::FoundationalChatAgent.foundational_workflow_definition?(arguments[:agent].presence || arguments[:flow])
        end
      end
    end
  end
end
