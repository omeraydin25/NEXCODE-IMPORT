# frozen_string_literal: true

module Gitlab
  module Duo
    module CodeReview
      # Parses a Duo Code Review exclusion rules file. Use it with Gitlab::Duo::TemplateProjectResolver#resolve.
      class AutomatedRulesParser < ::Gitlab::Duo::TemplateProjectFileParser
        FILE_PATH = ".gitlab/duo/mr-review-automated-rules.yaml"

        def file_path
          FILE_PATH
        end

        def invalid_file_message
          'Skipping invalid Duo Code Review exclusion rules file'
        end

        def parse(file)
          content = load_yaml(file.content)

          [AutomatedRules.new(layer: file.layer, patterns: normalize_rules(content['exclude']))]
        end

        # @note Rules from every group are combined. For each category, group rules replace the
        #   instance rules and project rules replace both.
        def merge(items)
          layers = items.group_by(&:layer)
          patterns = %i[instance group project].map { |layer| combine(layers[layer]) }.reduce(:merge)

          [AutomatedRules.new(layer: nil, patterns: patterns)]
        end

        private

        def combine(rules)
          Array(rules).each_with_object({}) do |item, acc|
            acc.merge!(item.patterns) { |_key, old, new| old + new }
          end
        end

        def normalize_rules(rules)
          return {} unless rules.is_a?(Hash)

          AutomatedRules::RULE_KEYS.each_with_object({}) do |key, normalized_rules|
            patterns = string_patterns(rules[key])
            normalized_rules[key] = patterns if patterns.any?
          end
        end

        def string_patterns(value)
          values = value.is_a?(Array) ? value : [value]

          values.filter_map do |pattern|
            pattern.to_s unless pattern.nil? || pattern.is_a?(Array) || pattern.is_a?(Hash)
          end
        end
      end
    end
  end
end
