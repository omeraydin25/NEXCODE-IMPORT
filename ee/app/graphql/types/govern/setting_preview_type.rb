# frozen_string_literal: true

module Types
  module Govern
    # rubocop:disable Graphql/AuthorizeTypes -- Preview row; the project's governSettingsPreview resolver authorizes.
    class SettingPreviewType < BaseObject
      graphql_name 'GovernSettingPreview'
      description 'How policies in the policy store govern one setting of a project.'

      authorize_granular_token parent_authorizes: :read_govern_policy

      field :path, GraphQL::Types::String,
        null: false,
        experiment: { milestone: '19.7' },
        description: 'Dotted context path of the setting.'

      field :state, ::Types::Govern::SettingPreviewStateEnum,
        null: false,
        experiment: { milestone: '19.7' },
        description: 'Strongest state of the policies that govern the setting.'

      field :expected, GraphQL::Types::JSON, # rubocop:disable Graphql/JSONType -- the compliant value takes any JSON type the setting does
        null: true,
        experiment: { milestone: '19.7' },
        description: 'Compliant value for the setting. Null when no policy behind the state names one.'

      field :actual, GraphQL::Types::JSON, # rubocop:disable Graphql/JSONType -- the current value takes any JSON type the setting does
        null: true,
        experiment: { milestone: '19.7' },
        description: 'Current value of the setting.'

      field :violated, GraphQL::Types::Boolean,
        null: false,
        experiment: { milestone: '19.7' },
        description: 'Indicates a policy behind the state reports the current value as a violation.'

      field :messages, [GraphQL::Types::String],
        null: false,
        experiment: { milestone: '19.7' },
        description: 'Block messages of the policies behind the state that report a violation.'

      field :overlapped, GraphQL::Types::Boolean,
        null: false,
        experiment: { milestone: '19.7' },
        description: 'Indicates the policies behind the state require different values.'

      field :policies, [::Types::Govern::SettingPreviewPolicyType],
        null: false,
        experiment: { milestone: '19.7' },
        description: 'Policies that govern the setting.'
    end
    # rubocop:enable Graphql/AuthorizeTypes
  end
end
