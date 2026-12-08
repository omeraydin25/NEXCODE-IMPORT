# frozen_string_literal: true

module Types
  module SecretsManagement
    class CiVariablesSecretsMigrationScanStatusEnum < BaseEnum
      graphql_name 'CiVariablesSecretsMigrationScanStatus'
      description 'Status of the Secret Detection scan of CI/CD variables.'

      value 'SCANNING', value: :scanning, description: 'Results are not ready yet.'
      value 'FINISHED', value: :finished, description: 'Scan finished.'
      value 'FAILED', value: :failed,
        description: 'Latest scan failed. Rule matches, if any, come from the last scan that finished.'
    end
  end
end
