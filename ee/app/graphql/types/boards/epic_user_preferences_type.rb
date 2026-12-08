# frozen_string_literal: true

module Types
  module Boards
    # rubocop: disable Graphql/AuthorizeTypes
    class EpicUserPreferencesType < BaseObject
      graphql_name 'BoardEpicUserPreferences'
      description 'Represents user preferences for a board epic'

      authorize_granular_token parent_authorizes: :read_epic

      field :collapsed, GraphQL::Types::Boolean,
        null: false,
        description: 'Indicates epic should be displayed as collapsed.'
    end
    # rubocop: enable Graphql/AuthorizeTypes
  end
end
