# frozen_string_literal: true

module Types
  module AccessLevels
    class GroupType < BaseObject
      graphql_name 'AccessLevelGroup'
      description 'Representation of a GitLab group.'

      authorize :read_group
      authorize_granular_token permissions: :read_group, boundary: :itself, boundary_type: :group

      field :id,
        type: GraphQL::Types::ID,
        null: false,
        description: 'ID of the group.'

      field :name,
        type: GraphQL::Types::String,
        null: false,
        description: 'Name of the group.'

      field :web_url,
        type: GraphQL::Types::String,
        null: false,
        description: 'Web URL of the group.'

      field :web_path, # rubocop:disable GraphQL/ExtractType -- web_url and web_path are distinct (absolute URL vs. relative path)
        type: GraphQL::Types::String,
        null: false,
        description: 'Web path of the group.'

      field :avatar_url,
        type: GraphQL::Types::String,
        null: true,
        description: 'Avatar URL of the group.'

      field :parent,
        type: AccessLevels::GroupType,
        null: true,
        description: 'Parent group.'

      def avatar_url
        object.avatar_url(only_path: false)
      end

      def web_path
        object.web_url(only_path: true)
      end
    end
  end
end
