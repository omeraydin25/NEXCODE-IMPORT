# frozen_string_literal: true

module Gitlab
  module Duo
    module CodeReview
      class AutomatedRules
        RULE_VALUE_READERS = {
          'target_branches' => ->(merge_request) { merge_request.target_branch },
          'source_branches' => ->(merge_request) { merge_request.source_branch },
          'authors' => ->(merge_request) { merge_request.author&.username }
        }.freeze
        RULE_KEYS = RULE_VALUE_READERS.keys.freeze

        attr_reader :layer, :patterns

        def initialize(layer:, patterns:)
          @layer = layer
          @patterns = patterns
        end

        def apply_to?(merge_request)
          RULE_VALUE_READERS.any? do |rule_key, value_reader|
            value = value_reader.call(merge_request)

            patterns.fetch(rule_key, []).any? { |pattern| wildcard_match?(pattern, value) }
          end
        end

        private

        def wildcard_match?(pattern, value)
          return false if value.nil? || pattern.include?("\0")

          File.fnmatch(pattern, value)
        end
      end
    end
  end
end
