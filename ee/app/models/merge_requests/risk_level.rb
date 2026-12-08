# frozen_string_literal: true

module MergeRequests
  module RiskLevel
    extend DeclarativeEnum

    key :risk_level
    name 'MergeRequestRiskLevel'
    description 'Risk level of a merge request or of an area it touches.'

    define do
      low value: 1, description: N_('Low risk.')
      medium value: 2, description: N_('Medium risk.')
      high value: 3, description: N_('High risk.')
      critical value: 4, description: N_('Critical risk.')
    end
  end
end
