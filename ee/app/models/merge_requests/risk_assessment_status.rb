# frozen_string_literal: true

module MergeRequests
  module RiskAssessmentStatus
    extend DeclarativeEnum

    key :status
    name 'MergeRequestRiskAssessmentStatus'
    description 'Status of a merge request risk assessment.'

    define do
      running value: 0, description: N_('Assessment is running.')
      completed value: 1, description: N_('Assessment has completed.')
      failed value: 2, description: N_('Assessment could not be completed.')
    end
  end
end
