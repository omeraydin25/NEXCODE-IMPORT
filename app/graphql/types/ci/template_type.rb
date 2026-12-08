# frozen_string_literal: true

module Types
  module Ci
    # rubocop: disable Graphql/AuthorizeTypes
    class TemplateType < BaseObject
      graphql_name 'CiTemplate'
      description 'GitLab CI/CD configuration template.'

      authorize_granular_token parent_authorizes: :read_template

      field :content, GraphQL::Types::String, null: false,
        description: 'Contents of the CI template.'
      field :name, GraphQL::Types::String, null: false,
        description: 'Name of the CI template.'
    end
    # rubocop: enable Graphql/AuthorizeTypes
  end
end
