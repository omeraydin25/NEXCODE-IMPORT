# frozen_string_literal: true

module Mcp
  module Tools
    module Orbit
      class ContextTool < ::Mcp::Tools::Base::BaseService
        include RateLimits

        Response = ::Mcp::Tools::Base::Response

        container_arguments record: { token: ->(token) { ::Analytics::Orbit::ContextToken.container_for(token) } }

        TOOL_NAME = 'get_orbit_context'
        ERROR_REASONS = {
          'not_found' => Response::Reason::NOT_FOUND,
          'invalid_token' => Response::Reason::BAD_REQUEST,
          'unsupported_type' => Response::Reason::BAD_REQUEST
        }.freeze

        DESCRIPTION = 'Read one GitLab entity in full and, with expand, its graph neighborhood: for an issue ' \
          'or merge request its description, assignees, labels, linked merge requests, author, and related ' \
          'items. Pass one token: Type[id] built from the type and id column of a query_graph row, with ' \
          'type MergeRequest, WorkItem, Issue, Epic, Job, or Pipeline, or a reference as GitLab writes it: ' \
          'group/project#iid, group/project!iid, group&iid (epic), project@ref, or a GitLab URL. ' \
          'Other types, such as Project, User, Definition, and File, are not supported.'

        INPUT_SCHEMA = {
          type: 'object',
          required: %w[token],
          additionalProperties: false,
          properties: {
            token: { type: 'string', description: 'One entity token, such as group/project#7.' },
            expand: { type: 'boolean', description: 'Attach the graph neighborhood. Leaves it out when omitted.' }
          }
        }.freeze

        def initialize(context:)
          super(name: TOOL_NAME)
          @context = context
        end

        def version
          '0.1.0'
        end

        def toolset
          :orbit
        end

        def description
          DESCRIPTION
        end

        def input_schema
          INPUT_SCHEMA
        end

        def annotations
          { title: 'Get Orbit context', readOnlyHint: true, idempotentHint: true, openWorldHint: false }
        end

        protected

        def perform(arguments = {})
          return rate_limited_error if query_throttled?

          unless ::Analytics::KnowledgeGraph::AuthorizationContext.for(current_user).has_enabled_namespaces?
            return Response.error('No Orbit enabled namespaces available', reason: Response::Reason::UNAUTHORIZED)
          end

          run(arguments)
        end

        private

        attr_reader :context

        delegate :current_user, :access_token, :request, to: :context, private: true

        def run(arguments)
          context = ::Analytics::Orbit::ContextService.new(
            current_user, arguments['token'], expand: arguments['expand'] == true, format: :llm,
            request_context: request_context, env: request.env, access_token: access_token
          ).execute

          text = ::Analytics::Orbit::ContextLlmFormatter.new(context).execute
          error_code = context[:entities].first&.dig(:error, :code)
          return Response.error(text, reason: ERROR_REASONS.fetch(error_code, Response::Reason::ERROR)) if error_code

          Response.success([{ type: Response::TEXT_CONTENT, text: text }])
        end

        def request_context
          ::Analytics::KnowledgeGraph::RequestContext.for_mcp_request(request, access_token: access_token)
        end
      end
    end
  end
end
