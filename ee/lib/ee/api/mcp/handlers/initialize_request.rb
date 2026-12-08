# frozen_string_literal: true

module EE
  module API
    module Mcp
      module Handlers
        module InitializeRequest
          extend ActiveSupport::Concern
          extend ::Gitlab::Utils::Override

          # Some MCP clients truncate server instructions at 2,048 characters, so keep
          # this text (and any text combined with it later) under that limit.
          DAP_FLOW_INSTRUCTIONS = 'When a GitLab task matches a GitLab Duo flow, for example ' \
            'reviewing a merge request with code_review/v1, fixing a failed pipeline with ' \
            'fix_pipeline/v1, or resolving a SAST vulnerability with resolve_sast_vulnerability/v1, ' \
            'prefer the flow: it runs in CI with the full project context. Call ' \
            'list_duo_agents_and_flows to find it. It uses GitLab credits and can push commits, ' \
            'open merge requests, or post comments as the user. Propose it to the user and confirm ' \
            'before starting, unless the user already asked for it. Before you start one by hand, ' \
            'call list_duo_agents_and_flows with include_triggers to check that no trigger already ' \
            'runs it for the same event.'
          USER_MEMORY_INSTRUCTIONS = 'At the start of a session, call get_user_memory with the current project or ' \
            "group to load the user's saved preferences."

          class_methods do
            extend ::Gitlab::Utils::Override
            include ::Mcp::Tools::DuoWorkflows::Availability

            override :server_instructions
            def server_instructions(current_user)
              return super unless available?(current_user)
              return DAP_FLOW_INSTRUCTIONS unless ::Feature.enabled?(:duo_user_memory, current_user)

              "#{DAP_FLOW_INSTRUCTIONS} #{USER_MEMORY_INSTRUCTIONS}"
            end
          end
        end
      end
    end
  end
end
