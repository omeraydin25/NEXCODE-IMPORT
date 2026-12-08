# frozen_string_literal: true

module Types
  module MergeRequests
    module RiskAssessment
      class RiskLevelEnum < BaseEnum
        graphql_name 'MergeRequestRiskLevel'

        declarative_enum ::MergeRequests::RiskLevel
      end
    end
  end
end
