# frozen_string_literal: true

module Types
  module Vulnerabilities
    module FindingCustomRiskScores
      # rubocop: disable Graphql/AuthorizeTypes -- part of aggregated payload, authorization handled upstream
      class FindingCustomRiskScoresSetPayloadType < BaseObject
        graphql_name 'FindingCustomRiskScoresSetPayload'

        authorize_granular_token skip_reason: :parent_authorizes

        field :assigned,
          Integer,
          null: true,
          description: 'Number of findings for which a custom risk score was successfully assigned.'

        field :removed,
          Integer,
          null: true,
          description: 'Number of findings for which a custom risk score was successfully removed.'

        field :skipped,
          Integer,
          null: true,
          description: 'Number of findings that were skipped due to errors or not found.'

        field :errors,
          [Types::Vulnerabilities::FindingCustomRiskScores::FindingCustomRiskScoresSetErrorType],
          null: false,
          description: 'Errors encountered during the mutation.'
      end
      # rubocop: enable Graphql/AuthorizeTypes
    end
  end
end
