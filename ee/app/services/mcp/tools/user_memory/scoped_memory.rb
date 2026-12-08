# frozen_string_literal: true

module Mcp
  module Tools
    module UserMemory
      # Shared behavior of the user memory tools. Ai::UserMemory::Service authorizes the
      # scope and picks the container (top-level group or organization).
      module ScopedMemory
        extend ActiveSupport::Concern

        include ::Mcp::Tools::DuoWorkflows::Availability

        SCOPE_PARAMS = %i[project_id group_id].freeze

        SAAS_UNAVAILABLE_MESSAGE = 'User memory isn\'t available for this project or group. Memory belongs to ' \
          'its top-level group, and you must be a member of that group or one of its subgroups, or have ' \
          'GitLab Duo access through it. Personal projects have no memory.'
        SELF_MANAGED_UNAVAILABLE_MESSAGE = 'User memory isn\'t available for this project or group. Memory ' \
          'belongs to its organization, and you must be a member of that organization. ' \
          'Personal projects have no memory.'

        SCOPE_SCHEMA_PROPERTIES = {
          project_id: {
            type: 'string',
            description: 'ID or full path of the project. Required if group_id is not provided.'
          },
          group_id: {
            type: 'string',
            description: 'ID or full path of the group. Required if project_id is not provided.'
          }
        }.freeze

        def available?(current_user)
          super && ::Feature.enabled?(:duo_user_memory, current_user)
        end

        # @note Ai::UserMemory::Service#container authorizes the scope.
        def authorize!(_params)
          true
        end

        protected

        # @note Memory belongs to the user, so granular tokens are checked on the user boundary.
        def auth_target(_params)
          current_user
        end

        def granular_boundary(_target)
          :user
        end

        private

        def memory_service
          ::Ai::UserMemory::Service.new(current_user)
        end

        def memory_scope(arguments)
          provided = SCOPE_PARAMS.select { |key| arguments[key].present? }
          raise ArgumentError, 'Provide exactly one of: project_id, group_id' unless provided.one?

          if provided.first == :project_id
            find_project!(arguments[:project_id].to_s)
          else
            find_group!(arguments[:group_id].to_s)
          end
        end

        def unavailable_response
          message = if ::Gitlab::Saas.feature_available?(:gitlab_com_subscriptions)
                      SAAS_UNAVAILABLE_MESSAGE
                    else
                      SELF_MANAGED_UNAVAILABLE_MESSAGE
                    end

          ::Mcp::Tools::Base::Response.error(message, reason: ::Mcp::Tools::Base::Response::Reason::UNAUTHORIZED)
        end

        def memory_version(content)
          Digest::SHA256.hexdigest(content.to_s)
        end

        def success_response(data)
          ::Mcp::Tools::Base::Response.success([{ type: 'text', text: ::Gitlab::Json.generate(data) }], data)
        end
      end
    end
  end
end
