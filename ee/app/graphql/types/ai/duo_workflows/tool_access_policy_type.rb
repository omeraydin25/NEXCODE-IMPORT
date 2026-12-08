# frozen_string_literal: true

module Types
  module Ai
    module DuoWorkflows
      class ToolAccessPolicyType < Types::BaseObject # rubocop:disable Graphql/AuthorizeTypes -- parent is already authorized
        graphql_name 'DuoWorkflowToolAccessPolicy'
        description 'Tool access policy the GitLab Duo Workflow Service enforces for a session.'

        authorize_granular_token parent_authorizes: :read_duo_workflow

        FIELD_SCOPES = [:api, :read_api, :ai_features, :ai_workflows].freeze

        def self.authorization_scopes
          FIELD_SCOPES
        end

        field :allow, [GraphQL::Types::String],
          scopes: FIELD_SCOPES,
          null: false,
          description: 'Tools that run without approval.'

        field :ask, [GraphQL::Types::String],
          scopes: FIELD_SCOPES,
          null: false,
          description: 'Tools that need approval before running.'

        field :deny, [GraphQL::Types::String],
          scopes: FIELD_SCOPES,
          null: false,
          description: 'Tools that are removed from the session.'

        field :ceiling, GraphQL::Types::Boolean,
          scopes: FIELD_SCOPES,
          null: true,
          description: 'Indicates the allowed tools also limit the tools the client pre-approves.'

        field :promote, [GraphQL::Types::String],
          scopes: FIELD_SCOPES,
          null: true,
          description: 'Tools that run without approval when the user turns on auto mode.'

        field :first_party_tools, [Types::Ai::DuoWorkflows::FirstPartyToolPermissionType],
          scopes: FIELD_SCOPES,
          null: true,
          description: 'Permission of each first-party tool.'

        def first_party_tools
          object[:first_party_tools]&.map { |name, permission| { name: name, permission: permission } }
        end
      end
    end
  end
end
