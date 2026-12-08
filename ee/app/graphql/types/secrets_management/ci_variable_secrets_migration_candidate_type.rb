# frozen_string_literal: true

module Types
  module SecretsManagement
    # rubocop:disable Graphql/AuthorizeTypes -- Reached only through CiVariablesSecretsMigrationType, which its resolver authorizes
    class CiVariableSecretsMigrationCandidateType < BaseObject
      graphql_name 'CiVariableSecretsMigrationCandidate'
      description 'CI/CD variable that looks like a secret.'

      authorize_granular_token parent_authorizes: :read_variable

      connection_type_class Types::CountableConnectionType

      field :variable, Types::Ci::ProjectVariableType,
        null: false,
        method: :itself,
        description: 'CI/CD variable.'

      field :reasons, [Types::SecretsManagement::CiVariablePotentialSecretReasonType],
        null: false,
        description: 'Reasons the variable looks like a secret.'

      field :default_branch, GraphQL::Types::String,
        null: true,
        calls_gitaly: true,
        description: 'Branch selected by default: `*` for an unprotected variable, otherwise the default branch ' \
          'of the project when it is in `branchOptions`, or else the first of them.'

      # @return [Array<SecretsManagement::CiVariablesMigration::Analysis::Reason>]
      def reasons
        analysis.reasons_for(object)
      end

      def default_branch
        analysis.default_branch_option(object)
      end

      private

      def analysis
        context[:ci_variables_migration_analysis]
      end
    end
    # rubocop:enable Graphql/AuthorizeTypes
  end
end
