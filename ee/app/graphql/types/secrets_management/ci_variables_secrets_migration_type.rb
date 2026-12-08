# frozen_string_literal: true

module Types
  module SecretsManagement
    # rubocop:disable Graphql/AuthorizeTypes -- CiVariablesSecretsMigrationResolver returns this only to users who can manage CI/CD variables and create secrets
    class CiVariablesSecretsMigrationType < BaseObject
      graphql_name 'CiVariablesSecretsMigration'
      description 'CI/CD variables of a project that look like secrets, to suggest migrating them to its ' \
        'secrets manager.'

      authorize_granular_token parent_authorizes: :read_variable

      field :scan_status, Types::SecretsManagement::CiVariablesSecretsMigrationScanStatusEnum,
        null: false,
        description: 'Status of the Secret Detection scan of the variables.'

      field :scanned_at, Types::TimeType,
        null: true,
        description: 'Timestamp of the last scan that finished or, when none has, of the first failed scan. ' \
          'Null while scanning.'

      field :potential_secrets, Types::SecretsManagement::CiVariableSecretsMigrationCandidateType.connection_type,
        null: true,
        description: 'Variables that look like secrets and can be migrated. ' \
          'Leaves out variables that a secret was already created from. Lists only masked and hidden ' \
          'variables while scanning. When a scan fails, keeps the rule matches of the last scan that finished.'

      field :branch_options, [GraphQL::Types::String],
        null: false,
        description: 'Branches the secret of any potential secret can be limited to: the exact names of the ' \
          'protected branches of the project and its group. A secret can also use `*`, all branches.'

      # @return [Time, nil]
      def scanned_at
        object.scan&.scanned_at
      end

      # @note The resolver returns no analysis when listing the candidates fails, so this response is a success.
      def potential_secrets
        object.candidates.payload[:variables]
      end
    end
    # rubocop:enable Graphql/AuthorizeTypes
  end
end
