# frozen_string_literal: true

module Mutations
  module Ai
    module FlowTriggers
      class Create < BaseMutation
        graphql_name 'AiFlowTriggerCreate'

        include ::Mutations::Ai::Catalog::AiCatalogSaveRateLimitable
        include ServiceResponsePayload

        authorize :create_ai_flow_trigger
        authorize_granular_token permissions: :create_ai_flow_trigger,
          boundaries: [
            { boundary_argument: :project_path, boundary_type: :project },
            { boundary_argument: :group_path, boundary_type: :group }
          ]

        argument :project_path, GraphQL::Types::ID,
          required: false,
          description: 'Full path of the project the AI flow trigger is associated with. ' \
            'Exactly one of `projectPath` or `groupPath` is required.'

        argument :group_path, GraphQL::Types::ID,
          required: false,
          experiment: { milestone: '19.7' },
          description: 'Full path of the group the AI flow trigger is associated with. ' \
            '`aiCatalogItemConsumerId` must be the group\'s `INHERITANCE` item configuration. ' \
            'Exactly one of `projectPath` or `groupPath` is required.'

        argument :user_id, ::Types::GlobalIDType[::User],
          prepare: ->(global_id, _ctx) { global_id&.model_id&.to_i },
          required: false,
          description: 'Service account for the AI flow trigger.'

        argument :description, GraphQL::Types::String,
          required: true,
          description: 'Description of the AI flow trigger.'

        argument :event_types, [GraphQL::Types::Int],
          required: false,
          description: 'Event types that triggers the AI flow.'

        argument :filter, GraphQL::Types::JSON, # rubocop:disable Graphql/JSONType -- filter schema is not model backend
          required: false,
          experiment: { milestone: '19.0' },
          description: 'Filter conditions for the AI flow trigger.'

        argument :goals, GraphQL::Types::JSON, # rubocop:disable Graphql/JSONType -- keyed by event type, not model backed
          required: false,
          experiment: { milestone: '19.5' },
          description: 'Goals for the AI flow trigger, keyed by event type.'

        argument :status_on_finish, GraphQL::Types::String,
          required: false,
          experiment: { milestone: '19.6' },
          description: copy_field_description(Types::Ai::FlowTriggerType, :status_on_finish)

        argument :ready_merge_requests_on_finish, GraphQL::Types::Boolean,
          required: false,
          validates: { allow_null: false },
          experiment: { milestone: '19.6' },
          description: copy_field_description(Types::Ai::FlowTriggerType, :ready_merge_requests_on_finish)

        argument :config_path, GraphQL::Types::String,
          required: false,
          description: 'Path to the configuration file for the AI flow trigger.'

        argument :ai_catalog_item_consumer_id, ::Types::GlobalIDType[::Ai::Catalog::ItemConsumer],
          prepare: ->(global_id, _ctx) { global_id&.model_id&.to_i },
          required: false,
          description: 'AI catalog item consumer to use instead of config_path.'

        argument :active, GraphQL::Types::Boolean,
          required: false,
          experiment: { milestone: '19.4' },
          description: 'Indicates whether the AI flow trigger is active. Defaults to true.'

        validates exactly_one_of: [:project_path, :group_path]

        field :ai_flow_trigger,
          Types::Ai::FlowTriggerType,
          description: 'Created AI flow trigger.'

        field :error_reason,
          Types::Ai::FlowTrigger::ErrorReasonEnum,
          null: true,
          experiment: { milestone: '19.6' },
          description: 'Machine-readable reason for the mutation error.'

        def resolve(project_path: nil, group_path: nil, **params)
          container = authorized_find!(project_path: project_path, group_path: group_path)

          if ai_catalog_save_rate_limited?
            return { ai_flow_trigger: nil, errors: [ai_catalog_save_rate_limited_message] }
          end

          container_args = group_path ? { group: container } : { project: container }
          response = ::Ai::FlowTriggers::CreateService
            .new(**container_args, current_user: context[:current_user])
            .execute(params)

          service_response_payload(response)
        end

        private

        def find_object(project_path:, group_path:)
          return ::Group.find_by_full_path(group_path) if group_path

          ::Project.find_by_full_path(project_path)
        end
      end
    end
  end
end
