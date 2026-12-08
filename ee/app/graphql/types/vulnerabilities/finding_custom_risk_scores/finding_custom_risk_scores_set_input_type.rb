# frozen_string_literal: true

module Types
  module Vulnerabilities
    module FindingCustomRiskScores
      class FindingCustomRiskScoresSetInputType < BaseInputObject
        graphql_name 'FindingCustomRiskScoresSetInput'

        argument :finding_uuid,
          GraphQL::Types::String,
          required: true,
          description: 'UUID of the vulnerability finding.'

        argument :risk_score,
          GraphQL::Types::Float,
          required: :nullable,
          description: 'Custom risk score for the finding, from 0.0 to 100.0. ' \
            'Rounded to one decimal place. Pass null to remove.'
      end
    end
  end
end
