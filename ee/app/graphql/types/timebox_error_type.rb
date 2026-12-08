# frozen_string_literal: true

# rubocop: disable Graphql/AuthorizeTypes

module Types
  class TimeboxErrorType < BaseObject
    graphql_name 'TimeboxReportError'
    description 'Explains why we could not generate a timebox report.'

    authorize_granular_token parent_authorizes: :read_milestone

    field :code, ::Types::TimeboxErrorReasonEnum,
      null: true,
      description: 'Machine readable code, categorizing the error.'
    field :message, ::GraphQL::Types::String,
      null: true,
      description: 'Human readable message explaining what happened.'
  end
end
# rubocop: enable Graphql/AuthorizeTypes
