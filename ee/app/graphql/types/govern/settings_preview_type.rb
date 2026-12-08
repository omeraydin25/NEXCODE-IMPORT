# frozen_string_literal: true

module Types
  module Govern
    # rubocop:disable Graphql/AuthorizeTypes -- Preview result; the project's governSettingsPreview resolver authorizes.
    class SettingsPreviewType < BaseObject
      graphql_name 'GovernSettingsPreview'
      description 'Preview of how policies in the policy store govern the settings of a project.'

      authorize_granular_token parent_authorizes: :read_govern_policy

      field :settings, [::Types::Govern::SettingPreviewType],
        null: false,
        experiment: { milestone: '19.7' },
        description: 'Settings of the project that policies govern, one per setting path. ' \
          'Empty when the preview is unavailable.'

      field :incomplete_policy_ids, [GraphQL::Types::Int],
        null: false,
        experiment: { milestone: '19.7' },
        description: 'IDs of the policies that can block a settings change but have no derived violation ' \
          'details. When not empty, a save can be refused for a setting the preview does not list.'

      field :undecided_policy_ids, [GraphQL::Types::Int],
        null: false,
        experiment: { milestone: '19.7' },
        description: 'IDs of the policies, in any mode, that the settings change trigger could not decide. ' \
          'When not empty, any save that changes a setting is refused.'

      field :error, GraphQL::Types::String,
        null: true,
        experiment: { milestone: '19.7' },
        description: 'Generic message when the preview could not be computed. Null on success.'

      def settings
        object.previews.values
      end
    end
    # rubocop:enable Graphql/AuthorizeTypes
  end
end
