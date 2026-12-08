# frozen_string_literal: true

module Mutations
  module Security
    module CiConfiguration
      class SetPreReceiveSecretDetection < BaseMutation
        graphql_name 'SetPreReceiveSecretDetection'

        include ResolvesProject

        description <<~DESC
          Enable/disable secret push protection for the given project.
        DESC

        argument :namespace_path, GraphQL::Types::ID,
          required: true,
          description: 'Full path of the namespace (project).'

        argument :enable, GraphQL::Types::Boolean,
          required: true,
          description: 'Desired status for secret push protection feature.'

        field :pre_receive_secret_detection_enabled, GraphQL::Types::Boolean,
          null: true,
          description: 'Whether the feature is enabled.'

        field :secret_push_protection_enabled, GraphQL::Types::Boolean,
          null: true,
          description: 'Whether the feature is enabled.'

        field :warnings, [GraphQL::Types::String],
          null: true,
          experiment: { milestone: '19.7' },
          description: 'Messages from warn-mode settings policies that flagged the change ' \
            'without blocking it. The setting was still updated.'

        authorize :enable_secret_push_protection

        authorize_granular_token permissions: :update_security_setting,
          boundary_argument: :namespace_path, boundary_type: :project

        def resolve(namespace_path:, enable:)
          project = authorized_find!(project_path: namespace_path)
          raise_resource_not_available_error! if project.self_or_ancestors_archived?

          response = ::Security::Configuration::SetSecretPushProtectionService
            .execute(current_user: current_user, project: project, enable: enable)

          { pre_receive_secret_detection_enabled: response.payload[:enabled],
            warnings: response.payload[:warnings].to_a, errors: response.errors }
        end

        private

        def find_object(project_path:)
          resolve_project(full_path: project_path)
        end
      end
    end
  end
end
