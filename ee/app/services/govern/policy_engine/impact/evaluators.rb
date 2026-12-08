# frozen_string_literal: true

module Govern
  module PolicyEngine
    module Impact
      # Picks the evaluator for a policy's rule set. Every rule kind the host can analyse
      # without the engine registers here; a rule set that mixes kinds, uses one with no
      # evaluator, or the engine cannot validate, has no host-side answer and yields nil.
      module Evaluators
        TYPE_KEY = 'type'

        # @raise [Gitlab::PolicyStore::ValidationError] if the store would refuse the rules,
        #   so the author gets the message a save would give
        def self.for(policy)
          return if unsupported_reason(policy.rules)

          evaluator_class(rule_types(policy.rules).first).from_violation_details(violation_details(policy))
        rescue ::Gitlab::PolicyStore::EngineError => error
          ::Gitlab::ErrorTracking.track_exception(error, policy_id: policy.id)
          nil
        end

        # @note Returns a code the API exposes; nil when an evaluator serves the set.
        def self.unsupported_reason(rules)
          types = rule_types(rules)

          return :mixed_rule_types if types.size > 1
          return :unsupported_rule_type unless evaluator_class(types.first)

          nil
        end

        def self.rule_types(rules)
          rules.map { |rule| rule.is_a?(Hash) ? rule[TYPE_KEY] : nil }.uniq
        end
        private_class_method :rule_types

        # @todo Choose the engine's dry run by trigger family, so custom Rego and mixed
        #   rule sets on settings triggers are analysed too,
        #   https://gitlab.com/gitlab-org/gitlab/-/work_items/642801
        def self.evaluator_class(type)
          Settings if type == ::Gitlab::PolicyStore::Rules::SETTING_VALIDATION
        end
        private_class_method :evaluator_class

        # @note A draft, or a policy saved before its details were derived, stores none,
        #   so the store validates its rules with its trigger to derive them.
        def self.violation_details(policy)
          return policy.violation_details.map(&:symbolize_keys) unless policy.violation_details.nil?

          ::Gitlab::PolicyStore.violation_details_for(rules: policy.rules, trigger_type: policy.trigger_type)
        end
        private_class_method :violation_details
      end
    end
  end
end
