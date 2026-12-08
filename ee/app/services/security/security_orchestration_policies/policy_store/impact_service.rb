# frozen_string_literal: true

module Security
  module SecurityOrchestrationPolicies
    module PolicyStore
      # Answers, for a policy that is not saved yet, which projects in its scope
      # violate its rules today. Only what the host can decide without the engine
      # is analysed: a rule kind without an evaluator needs the engine's dry run,
      # and a scope the resolver cannot cover exactly is reported, not over-counted.
      # Unavailable reasons are codes; the API and the editor word them.
      class ImpactService < BaseService
        # One run reads up to Impact::Analysis::MAX_PROJECTS projects.
        RATE_LIMIT_KEY = :govern_policy_impact

        def execute
          return forbidden_error unless authorized?(:read_govern_policy)
          # A project has no subtree of its own to analyse; the read services
          # accept it as a container, this one does not.
          return unsupported_container_error(project_message) if container.is_a?(::Project)
          # The shared default organization holds every tenant, as CreateService refuses too.
          return unsupported_container_error(default_organization_message) if shared_default_organization?
          return experiment_not_active_error unless experiment_active?
          return conflicting_scope_error if conflicting_scope?
          return missing_rules_error unless rules.is_a?(Array) && rules.any?

          validate_rules!
          validate_scope!

          reason = unavailable_reason
          return ServiceResponse.success(payload: { impact: unavailable(reason) }) if reason
          return rate_limited_error if rate_limited?

          ServiceResponse.success(payload: { impact: analyse })
        rescue ::Gitlab::PolicyStore::EngineError => error
          engine_error(error)
        rescue ::Gitlab::PolicyStore::ValidationError => error
          invalid_error(error.message)
        end

        private

        # @note Stringified like the store does before it reads a rule, so the GraphQL
        #   and REST shapes of a rule read the same.
        def rules
          @rules ||= params[:rules].map { |rule| rule.is_a?(Hash) ? rule.deep_stringify_keys : rule } if
            params[:rules].is_a?(Array)
        end

        # @note Every rule is compiled the way the store compiles it on save, so a draft
        #   rule the store would refuse is refused here with the same message.
        def validate_rules!
          rules.each_with_index do |rule, index|
            ::Gitlab::PolicyStore::RuleTranspiler.new(rule, rule_index: index).transpile
          end
        end

        # @note Compiling the document is what validates it, as the store does on save.
        def validate_scope!
          scope = params[:policy_scope]
          return if scope.nil?

          # The transpiler reads a non-Hash as "applies everywhere"; the store refuses it on save.
          raise ::Gitlab::PolicyStore::ValidationError, 'policy_scope must be a hash' unless scope.is_a?(Hash)

          ::Gitlab::PolicyStore::ScopeTranspiler.new(scope, policy_name: '').transpile
        end

        def shared_default_organization?
          namespace_id.nil? && organization_shared_across_tenants?
        end

        def unavailable_reason
          ::Govern::PolicyEngine::Impact::Evaluators.unsupported_reason(rules) ||
            ::Govern::PolicyEngine::Impact::ScopeSupport.unsupported_reason(
              params[:policy_scope], scope_rego: params[:scope_rego]
            )
        end

        def analyse
          policy = draft
          evaluator = ::Govern::PolicyEngine::Impact::Evaluators.for(policy)
          return unavailable(:violation_details_unavailable) unless evaluator

          ::Govern::PolicyEngine::Impact::Analysis.new(draft: policy, evaluator: evaluator).execute
        end

        def unavailable(reason)
          ::Govern::PolicyEngine::Impact::Result.unavailable(reason)
        end

        # @todo Take the author's trigger_type as a param, so the rules are validated against
        #   the schema the save will use. Every settings trigger shares one today,
        #   https://gitlab.com/gitlab-org/gitlab/-/work_items/642801
        def draft
          ::Govern::PolicyEngine::Impact::Draft.build(
            organization_id: organization.id, namespace_id: namespace_id, policy_scope: params[:policy_scope],
            rules: rules, trigger_type: ::Gitlab::PolicyStore::Triggers::PROJECT_SETTINGS_DRIFT_CHECKED
          )
        end

        def unsupported_container_error(message)
          ServiceResponse.error(message: message, reason: :unsupported_container)
        end

        def project_message
          s_('GovernPolicies|Impact analysis is not available for a project. ' \
            'Preview the policy from its group or organization.')
        end

        def default_organization_message
          s_('GovernPolicies|Impact analysis is not available for the default organization. ' \
            'Preview the policy from a group.')
        end

        def rate_limited?
          ::Gitlab::ApplicationRateLimiter.throttled?(RATE_LIMIT_KEY, scope: { user: current_user })
        end

        def rate_limited_error
          ServiceResponse.error(
            message: s_('GovernPolicies|Too many impact analyses were requested. Try again later.'),
            reason: :rate_limited
          )
        end

        def missing_rules_error
          invalid_error(s_('GovernPolicies|At least one rule is required'))
        end

        def invalid_error(message)
          ServiceResponse.error(message: message, reason: :invalid)
        end
      end
    end
  end
end
