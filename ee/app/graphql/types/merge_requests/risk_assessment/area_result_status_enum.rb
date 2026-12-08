# frozen_string_literal: true

module Types
  module MergeRequests
    module RiskAssessment
      class AreaResultStatusEnum < BaseEnum
        graphql_name 'MergeRequestRiskAreaResultStatus'
        description 'Merge request risk assessment outcome for an area.'

        value 'ASSESSED', value: 'assessed', description: 'Area was assessed.'
        value 'SKIPPED', value: 'skipped', description: 'Area was skipped because the area definition is not valid.'
      end
    end
  end
end
