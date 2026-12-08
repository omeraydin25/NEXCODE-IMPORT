# frozen_string_literal: true

module Types
  module Ai
    module DuoWorkflows
      class ToolCallGovernanceType < Types::BaseObject # rubocop:disable Graphql/AuthorizeTypes -- parent is already authorized
        graphql_name 'DuoWorkflowToolCallGovernance'
        description 'Verdict of the AI tool rules of the projects and groups a Duo Workflow tool call targets.'

        authorize_granular_token parent_authorizes: :read_duo_workflow

        FIELD_SCOPES = [:api, :read_api, :ai_features, :ai_workflows].freeze

        def self.authorization_scopes
          FIELD_SCOPES
        end

        field :permission, Types::Ai::ToolPermissionEnum,
          scopes: FIELD_SCOPES,
          null: false,
          description: 'Strictest permission across the session and the projects and groups the tool call names. ' \
            'Only the rules of the session can return `ASK`. A target that asks returns `ALLOW`.'

        field :governing_container_path, GraphQL::Types::String,
          scopes: FIELD_SCOPES,
          null: true,
          description: 'Full path of the project or group whose rules deny the tool call. ' \
            'Null unless the permission is `DENY` and the user can read that project or group.'

        field :message, GraphQL::Types::String,
          scopes: FIELD_SCOPES,
          null: true,
          description: 'Reason the tool call is denied. Null unless the permission is `DENY`.'

        # @return [String, nil]
        def governing_container_path
          object[:governing_container]&.full_path
        end
      end
    end
  end
end
