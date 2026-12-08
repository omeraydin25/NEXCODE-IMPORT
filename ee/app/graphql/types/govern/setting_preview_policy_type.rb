# frozen_string_literal: true

module Types
  module Govern
    # rubocop:disable Graphql/AuthorizeTypes -- Plain hash on a preview row; the project's governSettingsPreview resolver authorizes.
    class SettingPreviewPolicyType < BaseObject
      graphql_name 'GovernSettingPreviewPolicy'
      description 'Policy that governs a previewed project setting.'

      authorize_granular_token parent_authorizes: :read_govern_policy

      field :id, GraphQL::Types::Int, # rubocop:disable GraphQL/UnnecessaryFieldAlias -- BaseObject#id would return a global ID
        null: false,
        hash_key: :id,
        experiment: { milestone: '19.7' },
        description: 'ID of the policy.'

      field :name, GraphQL::Types::String,
        null: true,
        experiment: { milestone: '19.7' },
        description: 'Name of the policy.'

      field :mode, GraphQL::Types::String,
        null: false,
        experiment: { milestone: '19.7' },
        description: 'Enforcement mode of the policy.'

      field :state, ::Types::Govern::SettingPreviewStateEnum,
        null: false,
        experiment: { milestone: '19.7' },
        description: 'How the policy governs the setting.'

      field :expected, GraphQL::Types::JSON, # rubocop:disable Graphql/JSONType -- the compliant value takes any JSON type the setting does
        null: true,
        experiment: { milestone: '19.7' },
        description: 'Compliant value the policy requires. Null when the policy names none.'

      field :violated, GraphQL::Types::Boolean,
        null: false,
        experiment: { milestone: '19.7' },
        description: 'Indicates the policy reports the current value as a violation.'

      field :message, GraphQL::Types::String,
        null: true,
        experiment: { milestone: '19.7' },
        description: 'Block message of the policy. Null when the policy reports no violation or has no message.'

      field :web_path, GraphQL::Types::String,
        null: true,
        experiment: { milestone: '19.7' },
        description: 'Web path of the policy. Null when the current user cannot read the policies of the organization.'
    end
    # rubocop:enable Graphql/AuthorizeTypes
  end
end
