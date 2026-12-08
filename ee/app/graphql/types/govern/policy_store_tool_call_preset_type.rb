# frozen_string_literal: true

module Types
  module Govern
    # rubocop:disable Graphql/AuthorizeTypes -- Static catalog value object; gating happens in the resolver.
    class PolicyStoreToolCallPresetType < BaseObject
      graphql_name 'PolicyStoreToolCallPreset'
      description 'Built-in AI tool call rule available when creating a policy in the policy store.'

      authorize_granular_token skip_reason: :parent_authorizes

      field :id, # rubocop: disable GraphQL/FieldHashKey -- BaseObject#id calls to_global_id on plain hashes; explicit override required
        GraphQL::Types::ID,
        null: false,
        experiment: { milestone: '19.7' },
        description: 'Stable identifier of the preset, kept as `preset_id` on rules created from it.'

      field :name, GraphQL::Types::String,
        null: false,
        experiment: { milestone: '19.7' },
        description: 'Human-readable name of the preset.'

      field :description, GraphQL::Types::String,
        null: false,
        experiment: { milestone: '19.7' },
        description: 'What the preset matches.'

      field :target, GraphQL::Types::String,
        null: false,
        experiment: { milestone: '19.7' },
        description: 'Kind of tool call the preset matches: `command`, `file`, or `mcp`.'

      field :value, GraphQL::Types::JSON, # rubocop:disable Graphql/JSONType -- the rule value is stored and sent back as this same JSON
        null: false,
        experiment: { milestone: '19.7' },
        description: 'Value of the `ai_tool_call_control` rule: its target, RE2 patterns, and file operations.'

      field :action, GraphQL::Types::String,
        null: false,
        experiment: { milestone: '19.7' },
        description: 'Default action of the preset: `block` or `ask_user`.'

      field :message, GraphQL::Types::String,
        null: false,
        experiment: { milestone: '19.7' },
        description: 'Default message shown to the developer when the preset matches.'

      field :enabled, GraphQL::Types::Boolean,
        null: false,
        experiment: { milestone: '19.7' },
        description: 'Indicates the preset is enabled by default.'

      # @note BaseObject#id builds a GlobalID, which these plain hash catalog entries lack.
      def id
        object[:id]
      end

      def target
        object[:value]['target']
      end
    end
    # rubocop:enable Graphql/AuthorizeTypes
  end
end
