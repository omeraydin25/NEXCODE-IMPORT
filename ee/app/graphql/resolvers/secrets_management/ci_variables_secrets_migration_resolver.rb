# frozen_string_literal: true

module Resolvers
  module SecretsManagement
    class CiVariablesSecretsMigrationResolver < BaseResolver
      include ::SecretsManagement::ResolverErrorHandling

      type ::Types::SecretsManagement::CiVariablesSecretsMigrationType, null: true

      authorize_granular_token permissions: :read_variable, boundary: :project, boundary_type: :project

      extras [:lookahead]

      alias_method :secrets_manager, :object

      def resolve(lookahead:)
        project = secrets_manager.project
        return unless Feature.enabled?(:secrets_manager_ci_variables_migration_phase1, project)
        return unless secrets_manager.active?

        analysis = ::SecretsManagement::CiVariablesMigration::Analysis.new(project, current_user)
        return unless analysis.allowed?
        # Here rather than in the migration type, so OpenBao errors go through the resolver's error handling.
        return if lookahead.selects?(:potential_secrets) && candidates_unavailable?(analysis)

        # Scoped to this field, so candidates in aliased queries for several projects read their own.
        context.scoped_set!(:ci_variables_migration_analysis, analysis)
        analysis
      end

      private

      # @note An unreachable OpenBao makes the field null, as the capability lookup does, instead of failing the
      #   whole request.
      def candidates_unavailable?(analysis)
        analysis.candidates.error?
      rescue ::SecretsManagement::SecretsManagerClient::ConnectionError,
        ::SecretsManagement::SecretsManagerClient::ServiceUnavailableError
        true
      end
    end
  end
end
