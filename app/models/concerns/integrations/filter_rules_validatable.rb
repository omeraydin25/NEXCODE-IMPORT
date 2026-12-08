# frozen_string_literal: true

module Integrations
  # Validates a `filter` JSONB attribute holding Gitlab::FilterEvaluator rule
  # groups keyed by event scope. Includers override `allowed_filter_fields` to
  # declare which rule fields, and which values per field, each scope accepts.
  module FilterRulesValidatable
    extend ActiveSupport::Concern

    MAX_FILTER_RULES_PER_SCOPE = 10
    MAX_FILTER_VALUES_PER_RULE = 50

    private

    # @note Only scopes with an explicit field allowlist are accepted, so an error never
    #   advertises a scope that can hold no rules.
    def allowed_filter_scopes
      allowed_filter_fields.keys
    end

    # @return [Hash{String => Hash{String => Array<String>, nil}}] a nil value list allows any value
    def allowed_filter_fields
      {}
    end

    def validate_filter_rules
      return unless filter.is_a?(Hash)
      return if filter.blank?

      validate_filter_scopes

      filter.each do |key, group|
        scope = key.to_s
        next unless allowed_filter_scopes.include?(scope)

        allowed_fields = allowed_filter_fields[scope] || {}

        validate_filter_depth(scope, group)
        validate_group_rules_present(scope, group)

        rules = collect_leaf_rules(group)
        validate_filter_size(scope, rules)
        validate_rule_fields_present(scope, rules)
        validate_rule_fields(scope, rules, allowed_fields)

        known_rules = rules.select { |rule| allowed_fields.key?(rule['field']) }
        validate_rule_value_presence(scope, known_rules)
        validate_rule_values(scope, known_rules, allowed_fields)
      end
    end

    def validate_filter_scopes
      unsupported = filter.keys.map(&:to_s) - allowed_filter_scopes
      return if unsupported.empty?

      errors.add(:filter,
        "contains unsupported event scopes: #{unsupported.join(', ')}. " \
          "Allowed scopes are: #{allowed_filter_scopes.presence&.join(', ') || 'none'}")
    end

    def validate_filter_size(scope, rules)
      if rules.size > MAX_FILTER_RULES_PER_SCOPE
        errors.add(:filter, "for #{scope} has more than #{MAX_FILTER_RULES_PER_SCOPE} rules")
      end

      return unless rules.any? { |rule| Array(rule['value']).size > MAX_FILTER_VALUES_PER_RULE }

      errors.add(:filter, "for #{scope} has a rule with more than #{MAX_FILTER_VALUES_PER_RULE} values")
    end

    def validate_rule_fields(scope, rules, allowed_fields)
      invalid_fields = rules.filter_map { |rule| rule['field'] unless allowed_fields.key?(rule['field']) }.uniq
      return if invalid_fields.empty?

      errors.add(:filter,
        "contains invalid fields for #{scope}: #{invalid_fields.join(', ')}. " \
          "Allowed fields are: #{allowed_fields.keys.join(', ')}")
    end

    # @note A group without an explicit type reads as a condition to both this validator
    #   and the evaluator, which then fails the whole scope at delivery time.
    def validate_rule_fields_present(scope, rules)
      return if rules.all? { |rule| rule['field'].present? }

      errors.add(:filter,
        "for #{scope} has a rule without a field. Nested groups need \"type\": \"group\"")
    end

    # @note An empty rule group evaluates to false under match "any", silencing the scope.
    def validate_group_rules_present(scope, group)
      return unless empty_rule_group?(group)

      errors.add(:filter, "for #{scope} has a rule group with no rules")
    end

    def empty_rule_group?(group, depth = 1)
      return false unless group.is_a?(Hash)
      return false if depth > Gitlab::FilterEvaluator::MAX_DEPTH
      return true if Array(group['rules']).empty?

      Array(group['rules']).any? do |rule|
        rule.is_a?(Hash) && rule['type'] == 'group' && empty_rule_group?(rule, depth + 1)
      end
    end

    # @note Rules nested deeper than the evaluator can walk would never be checked here
    #   and would make the whole scope fail to evaluate at delivery time.
    def validate_filter_depth(scope, group)
      return unless exceeds_max_depth?(group)

      errors.add(:filter,
        "for #{scope} nests rule groups deeper than #{Gitlab::FilterEvaluator::MAX_DEPTH} levels")
    end

    def exceeds_max_depth?(group, depth = 1)
      return false unless group.is_a?(Hash)
      return true if depth > Gitlab::FilterEvaluator::MAX_DEPTH

      Array(group['rules']).any? do |rule|
        rule.is_a?(Hash) && rule['type'] == 'group' && exceeds_max_depth?(rule, depth + 1)
      end
    end

    # @note Blank values (nil, empty strings, empty arrays) pass the JSON schema but can
    #   never match an event, so reject them explicitly.
    def validate_rule_value_presence(scope, rules)
      rules.filter_map { |rule| rule['field'] if blank_rule_value?(rule) }.uniq.each do |field|
        errors.add(:filter, "#{field} values for #{scope} can't be blank")
      end
    end

    def validate_rule_values(scope, rules, allowed_fields)
      allowed_fields.each do |field, allowed_values|
        next if allowed_values.nil?

        values = rules.select { |rule| rule['field'] == field }.flat_map { |rule| Array(rule['value']) }
        invalid_values = values.reject { |value| blank_filter_value?(value) }.uniq - allowed_values
        next if invalid_values.empty?

        errors.add(:filter,
          "contains invalid #{field} values for #{scope}: #{invalid_values.join(', ')}. " \
            "Allowed values are: #{allowed_values.join(', ')}")
      end
    end

    def blank_rule_value?(rule)
      blank_filter_value?(rule['value']) || Array(rule['value']).any? { |value| blank_filter_value?(value) }
    end

    # @note false is a meaningful filter value, not a blank.
    def blank_filter_value?(value)
      value != false && value.blank?
    end

    # @return [Array<Hash>] leaf rules, descending up to Gitlab::FilterEvaluator::MAX_DEPTH
    def collect_leaf_rules(group, depth = 1)
      return [] unless group.is_a?(Hash)
      return [] if depth > Gitlab::FilterEvaluator::MAX_DEPTH

      Array(group['rules']).flat_map do |rule|
        next [] unless rule.is_a?(Hash)

        rule['type'] == 'group' ? collect_leaf_rules(rule, depth + 1) : [rule]
      end
    end
  end
end
