# frozen_string_literal: true

module Types
  module Security
    # rubocop: disable Graphql/AuthorizeTypes -- Authorization is done in the resolver layer
    class VulnerabilitiesResolvedBySourceType < BaseObject
      graphql_name 'VulnerabilitiesResolvedBySource'
      description 'Number of vulnerabilities resolved by a single source'
      authorize_granular_token parent_authorizes: :read_vulnerability

      field :source, ::Types::Security::VulnerabilityResolutionSourceEnum, null: false,
        description: 'Source that resolved the vulnerabilities.'

      field :count, GraphQL::Types::Int, null: false,
        description: 'Number of vulnerabilities resolved by the source.'
    end
    # rubocop: enable Graphql/AuthorizeTypes
  end
end
