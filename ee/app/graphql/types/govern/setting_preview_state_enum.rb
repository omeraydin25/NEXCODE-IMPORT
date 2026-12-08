# frozen_string_literal: true

module Types
  module Govern
    class SettingPreviewStateEnum < BaseEnum
      graphql_name 'GovernSettingPreviewState'
      description 'How policies in the policy store govern a project setting.'

      value 'LOCKED', value: :locked, experiment: { milestone: '19.7' },
        description: 'Enforced policy blocks a settings change that leaves the setting noncompliant.'
      value 'MONITORED', value: :monitored, experiment: { milestone: '19.7' },
        description: 'Enforced policy checks the setting but does not block a settings change.'
      value 'WARN', value: :warn, experiment: { milestone: '19.7' },
        description: 'Policy in warn mode flags a noncompliant value.'
      value 'UNDECIDED', value: :undecided, experiment: { milestone: '19.7' },
        description: 'Policy could not be evaluated.'
    end
  end
end
