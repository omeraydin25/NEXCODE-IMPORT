# frozen_string_literal: true

module Types
  module Ai
    module UserMemory
      class UserMemoryType < BaseObject
        graphql_name 'AiUserMemory'
        description 'User-level AI memory content.'

        authorize :read_ai_user_memory
        authorize_granular_token permissions: :read_ai_user_memory,
          boundary: :user, boundary_type: :user

        field :content, GraphQL::Types::String,
          null: false,
          description: 'Free-form text content of the user memory.'

        field :updated_at, Types::TimeType,
          null: false,
          description: 'Timestamp when the memory was last updated.'

        field :created_at, Types::TimeType,
          null: false,
          description: 'Timestamp when the memory was created.'
      end
    end
  end
end
