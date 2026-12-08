# frozen_string_literal: true

module Types
  module MergeRequests
    module RiskAssessment
      class CriteriaLayerEnum < BaseEnum
        graphql_name 'MergeRequestRiskCriteriaLayer'
        description 'Layer that defines merge request risk assessment criteria.'

        value 'INSTANCE', value: 'instance', description: 'Instance criteria.'
        value 'GROUP', value: 'group', description: 'Group criteria.'
        value 'PROJECT', value: 'project', description: 'Project criteria.'
      end
    end
  end
end
