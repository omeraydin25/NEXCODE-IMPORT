# frozen_string_literal: true

module Types
  module SecretsManagement
    class CiVariablePotentialSecretReasonKindEnum < BaseEnum
      graphql_name 'CiVariablePotentialSecretReasonKind'
      description 'Kind of reason a CI/CD variable looks like a secret.'

      value 'SECRET_DETECTION_RULE', value: 'secret_detection_rule',
        description: 'Variable matches a Secret Detection rule.'
      value 'MASKED', value: 'masked', description: 'Variable is masked but not hidden.'
      value 'HIDDEN', value: 'hidden', description: 'Variable is hidden.'
    end
  end
end
