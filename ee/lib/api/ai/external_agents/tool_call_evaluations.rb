# frozen_string_literal: true

module API
  module Ai
    module ExternalAgents
      class ToolCallEvaluations < ::API::Base
        include APIGuard

        feature_category :ai_governance

        allow_access_with_scope :ai_workflows

        before do
          authenticate!
        end

        helpers do
          include ::Gitlab::Utils::StrongMemoize

          def evaluated_project
            project = find_project(params[:id])
            forbidden! unless project && can?(current_user, :read_project, project)

            project
          end
          strong_memoize_attr :evaluated_project
        end

        resource :projects, requirements: ::API::NAMESPACE_OR_PROJECT_REQUIREMENTS do
          before do
            not_found! unless Feature.enabled?(:ai_agent_tool_call_policies, evaluated_project.root_ancestor)
          end

          namespace ':id/ai_agent/tool_call_evaluations' do
            desc 'Create an AI agent tool call evaluation' do
              detail 'Returns whether policies allow the tool call, ask the developer to confirm it, or deny it, ' \
                'before the agent runs it. Returns `404` only when the `ai_agent_tool_call_policies` feature ' \
                'flag is disabled for the top-level group. A project without tool call policies gets `allow`.'
              success code: 200, model: ::API::Entities::Ai::ExternalAgents::ToolCallDecision
              failure [
                { code: 400, message: 'Bad request' },
                { code: 401, message: 'Unauthorized' },
                { code: 403, message: 'Forbidden' },
                { code: 404, message: 'Not found' },
                { code: 429, message: 'Too many requests' }
              ]
              tags %w[projects ai_agent_tool_call_evaluations]
              hidden true
            end
            params do
              requires :harness, type: String, allow_blank: false, limit: 255,
                desc: 'The agent harness that is about to run the tool.'
              requires :session_id, type: String, allow_blank: false, limit: 255,
                desc: 'The agent session the tool call belongs to.'
              optional :tool_call_id, type: String, allow_blank: false, limit: 255,
                desc: 'The ID the model gave the tool call. The same tool call keeps the same ID when it is ' \
                  'evaluated again.'
              optional :can_ask_user, type: Boolean, default: true,
                desc: 'Whether the session can show the developer an approval prompt. When `false`, ' \
                  'a policy that asks returns `allow`.'
              optional :user_approved, type: Boolean, default: false,
                desc: 'Whether the developer already approved this tool call after an earlier `ask`. ' \
                  'GitLab evaluates the call again and records the matched policies only if it now denies the call.'
              requires :tool, type: Hash, desc: 'The tool about to run.' do
                requires :name, type: String, allow_blank: false, limit: 255, desc: 'The tool name.'
                requires :facet, type: String, values: ::Govern::PolicyEngine::ToolCallContext::FACETS,
                  desc: 'Which kind of tool call this is.'
              end
              optional :command, type: Hash, desc: 'The command, required when the facet is `command`.' do
                requires :raw, type: String, allow_blank: false, desc: 'The command string.'
              end
              optional :file, type: Hash, desc: 'The file operation, required when the facet is `file`.' do
                requires :operation, type: String, values: %w[read write edit delete], desc: 'The file operation.'
                requires :path, type: String, allow_blank: false, limit: 4096, desc: 'The file path.'
              end
              optional :mcp, type: Hash, desc: 'The MCP tool, required when the facet is `mcp`.' do
                requires :server, type: String, allow_blank: false, limit: 255, desc: 'The MCP server name.'
                requires :tool, type: String, allow_blank: false, limit: 255, desc: 'The MCP tool name.'
              end
            end
            route_setting :lifecycle, :experiment
            route_setting :tier, :ultimate
            route_setting :authorization, permissions: :create_ai_agent_tool_call_evaluation,
              boundary_type: :project
            post do
              authorize! :create_ai_agent_tool_call_evaluation, evaluated_project
              check_rate_limit!(:ai_agent_tool_call_evaluation,
                scope: { user: current_user, project: evaluated_project })

              tool_call = declared_params(include_missing: false).to_h.deep_stringify_keys
              can_ask_user = tool_call.delete('can_ask_user')
              user_approved = tool_call.delete('user_approved')
              facet = tool_call.dig('tool', 'facet')

              if ::Govern::PolicyEngine::ToolCallContext::FACETS_WITH_OBJECT.include?(facet) && !tool_call.key?(facet)
                bad_request!("#{facet} is required when tool facet is #{facet}")
              end

              verdict = ::Govern::PolicyEngine::ToolCallGate.new(
                project: evaluated_project, actor: current_user, tool_call: tool_call, can_ask_user: can_ask_user
              ).execute

              unless user_approved && verdict.decision != ::Govern::PolicyEngine::ToolCallGate::DENY
                ::Govern::PolicyEngine::ToolCallAuditEventService.new(
                  project: evaluated_project, actor: current_user, tool_call: tool_call, verdict: verdict
                ).execute
              end

              status :ok
              present verdict, with: ::API::Entities::Ai::ExternalAgents::ToolCallDecision
            end
          end
        end
      end
    end
  end
end
