# frozen_string_literal: true

module SecretsManagement
  module CiVariablesMigration
    # Per-request facts about the project's CI/CD variables that look like secrets.
    class Analysis
      include Gitlab::Utils::StrongMemoize

      ALL_BRANCHES = '*'

      Reason = Struct.new(:kind, :rule_id, :title, keyword_init: true)

      def initialize(project, current_user)
        @project = project
        @current_user = current_user
      end

      # @return [Boolean] whether the user can read CI/CD variables and create secrets
      def allowed?
        return false unless Ability.allowed?(current_user, :read_variable, project)

        capabilities['create']
      end

      # @return [VariableScanService::Result, nil] nil while no scan result is cached
      def scan
        VariableScanService.new(project).execute
      end
      strong_memoize_attr :scan

      # @return [Symbol] :scanning, :finished, or :failed
      def scan_status
        return :scanning unless scan

        scan.finished? ? :finished : :failed
      end

      # @note Whether a variable can be migrated is decided separately, so this lists those that can't too.
      #   Masked and hidden variables come from their own settings, so they're listed while the scan runs.
      #   A failed scan keeps the rule matches of the last scan that finished.
      # @return [ActiveRecord::Relation<Ci::Variable>] masked and hidden variables, and the ones a rule matched
      def potential_secrets
        variables = project.variables.masked
        return variables if scan.nil? || scan.matched_ids.empty?

        variables.or(project.variables.id_in(scan.matched_ids))
      end

      # @note Calls OpenBao once and reads no variable values. A masked value can't refer to other variables, and
      #   matched values that do are left out, as the last scan recorded them.
      # @return [ServiceResponse] with payload `variables`, the potential secrets that can become a secret, and
      #   `secret_names`, the names of the project's secrets; or the list service's error
      def candidates
        response = ProjectSecrets::ListService.new(project, current_user).execute(include_rotation_info: false)
        return response if response.error?

        secrets = response.payload[:secrets]
        variables = potential_secrets
          .migratable_to_secrets(secrets.map(&:name))
          .id_not_in(secrets.filter_map(&:migrated_from_variable_id) + Array(scan&.referencing_ids))
        variables = variables.unprotected if branch_options.empty?

        ServiceResponse.success(payload: { variables: variables, secret_names: secrets.map(&:name) })
      end
      strong_memoize_attr :candidates

      # @return [Array<String>] the branches any variable's secret can be limited to: the exact names of the
      #   project's protected branches, including the group's
      def branch_options
        project.all_protected_branches.reject(&:wildcard?).map(&:name).uniq.sort
      end
      strong_memoize_attr :branch_options

      # @param branch [String]
      # @return [Boolean] whether a secret can be limited to the branch: `*`, all branches, or a branch option
      def branch_allowed?(branch)
        branch == ALL_BRANCHES || branch_options.include?(branch)
      end

      # @param variable [Ci::Variable]
      # @return [String, nil] the branch selected by default: `*` for an unprotected variable, otherwise the
      #   project's default branch when it's a branch option, or else the first option
      def default_branch_option(variable)
        return ALL_BRANCHES unless variable.protected?

        default_branch = project.default_branch
        branch_options.include?(default_branch) ? default_branch : branch_options.first
      end

      # @note A hidden variable is always masked too, so it reports "hidden" instead of "masked".
      # @param variable [Ci::Variable] one of the potential secrets
      # @return [Array<Reason>]
      def reasons_for(variable)
        reasons = scan ? rule_reasons_for(variable) : []

        if variable.hidden?
          reasons + [Reason.new(kind: 'hidden')]
        elsif variable.masked?
          reasons + [Reason.new(kind: 'masked')]
        else
          reasons
        end
      end

      private

      attr_reader :project, :current_user

      # @param variable [Ci::Variable]
      # @return [Array<Reason>]
      def rule_reasons_for(variable)
        scan.rule_matches_for(variable).map do |match|
          Reason.new(kind: 'secret_detection_rule', rule_id: match.rule_id, title: match.title)
        end
      end

      # @return [Hash{String => Boolean}] the user's effective capabilities on the project's secrets, which also
      #   reflect entitlement and read-only mode
      def capabilities
        UserPermissions::ProjectEffectiveCapabilitiesService.new(
          secrets_manager: project.secrets_manager,
          current_user: current_user,
          resource: project
        ).execute
      end
    end
  end
end
