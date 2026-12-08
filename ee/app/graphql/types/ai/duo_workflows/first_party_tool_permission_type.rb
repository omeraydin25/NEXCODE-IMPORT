# frozen_string_literal: true

module Types
  module Ai
    module DuoWorkflows
      class FirstPartyToolPermissionType < Types::BaseObject # rubocop:disable Graphql/AuthorizeTypes -- parent is already authorized
        graphql_name 'DuoWorkflowFirstPartyToolPermission'
        description 'Permission of a first-party tool in a session\'s tool access policy.'

        authorize_granular_token parent_authorizes: :read_duo_workflow

        FIELD_SCOPES = [:api, :read_api, :ai_features, :ai_workflows].freeze

        def self.authorization_scopes
          FIELD_SCOPES
        end

        field :name, GraphQL::Types::String,
          scopes: FIELD_SCOPES,
          null: false,
          description: 'Name of the tool.'

        field :permission, Types::Ai::ToolPermissionEnum,
          scopes: FIELD_SCOPES,
          null: false,
          description: 'Permission of the tool.'
      end
    end
  end
end
