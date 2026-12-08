# frozen_string_literal: true

module API
  module Entities
    module Ai
      module DuoWorkflows
        class Workflow < Grape::Entity
          expose :id, documentation: { type: 'Integer', desc: 'ID of the flow.' }
          expose :web_url,
            documentation: {
              type: 'String',
              example: 'https://gitlab.example.com/group/project/-/automate/agent-sessions/42',
              desc: 'URL of the session in the GitLab UI. For a group session, the URL is on the top-level group.'
            }
          expose :project_id,
            documentation: {
              type: 'Integer',
              desc: 'ID of the associated project. `null` if not set.'
            }
          expose :namespace_id,
            documentation: {
              type: 'Integer',
              desc: 'ID of the associated namespace. `null` if not set.'
            }
          expose :service_account_id,
            documentation: {
              type: 'Integer',
              desc: 'ID of the service account the flow runs as. `null` if not set.'
            }
          expose :agent_privileges,
            documentation: {
              type: 'Integer',
              is_array: true,
              desc: 'Privilege IDs assigned to the agent.'
            }
          expose :agent_privileges_names,
            documentation: {
              type: 'String',
              is_array: true,
              desc: 'Names corresponding to `agent_privileges`.'
            }
          expose :pre_approved_agent_privileges,
            documentation: {
              type: 'Integer',
              is_array: true,
              desc: 'Privilege IDs the agent can use without asking for approval.'
            }
          expose :pre_approved_agent_privileges_names,
            documentation: {
              type: 'String',
              is_array: true,
              desc: 'Names corresponding to `pre_approved_agent_privileges`.'
            }
          expose :workflow_definition, documentation: { type: 'String', desc: 'Flow type identifier.' }
          expose :status_name, as: :status,
            documentation: {
              type: 'String',
              desc: 'Current flow status. Possible values: `created`, `running`, `paused`, `finished`, `failed`, ' \
                '`stopped`, `input_required`, `plan_approval_required`, `tool_call_approval_required`, or `idle`. ' \
                'GitLab might add new values.'
            }
          expose :summary, documentation: { type: 'String', desc: 'Short text summary of the workflow.' }
          expose :title, documentation: { type: 'String', desc: 'Title of the session.' }
          expose :allow_agent_to_request_user,
            documentation: {
              type: 'Boolean',
              desc: 'If `true`, the agent can pause for user input.'
            }
          expose :image,
            documentation: {
              type: 'String',
              desc: 'Container image for CI pipeline execution. `null` if not set.'
            }
          expose :environment, documentation: { type: 'String', desc: 'Execution environment. `null` if not set.' }
          expose :ai_catalog_item_version_id,
            documentation: {
              type: 'Integer',
              desc: 'ID of the AI Catalog item version. `null` if not set.'
            }

          def agent_privileges_names
            object.agent_privileges.map do |privilege|
              ::Ai::DuoWorkflows::Workflow::AgentPrivileges::ALL_PRIVILEGES[privilege][:name]
            end
          end

          def pre_approved_agent_privileges_names
            object.pre_approved_agent_privileges.map do |privilege|
              ::Ai::DuoWorkflows::Workflow::AgentPrivileges::ALL_PRIVILEGES[privilege][:name]
            end
          end

          expose :workload,
            documentation: {
              type: 'Hash',
              desc: 'Information about the workload: its `id` and a status `message`. ' \
                'The `id` is `null` if no workload was created, for example when `start_workflow` is not `true`.'
            } do |_, opts|
            opts[:workload]
          end

          expose :mcp_enabled?, as: :mcp_enabled,
            documentation: {
              type: 'Boolean',
              desc: 'If `true`, MCP (Model Context Protocol) tools are enabled for the flow.'
            }
          expose :incremental_checkpoints_enabled?, as: :incremental_checkpoints_enabled,
            documentation: {
              type: 'Boolean',
              desc: 'If `true`, the workflow stores checkpoints incrementally. `true` for all new workflows. ' \
                'Older workflows can return `false`.'
            }

          expose :gitlab_url, documentation: { type: 'String', desc: 'Base URL of the GitLab instance.' } do |_|
            Gitlab.config.gitlab.url
          end
        end
      end
    end
  end
end
