# frozen_string_literal: true

module Gitlab
  module Duo
    module RiskAssessment
      class Area
        include Gitlab::Utils::StrongMemoize

        RISK_LEVELS = %w[low medium high critical].freeze
        # File.fnmatch? tries every combination of brace alternatives, so the matching time grows
        # with the product of the alternatives in each group. These limits keep that product small.
        MAX_BRACE_GROUPS = 5
        MAX_COMMAS = 20

        attr_reader :name, :file_filters, :minimum_level, :criteria, :layer, :project_id, :commit_sha

        def initialize(name:, file_filters:, minimum_level:, criteria:, layer:, project_id:, commit_sha:)
          @name = name
          @file_filters = file_filters
          @minimum_level = minimum_level
          @criteria = criteria
          @layer = layer
          @project_id = project_id
          @commit_sha = commit_sha
        end

        def valid?
          errors.empty?
        end

        def errors
          [].tap do |messages|
            messages << "'name' is missing" unless present_string?(name)
            messages.concat(Array(file_filters_error))
            messages << "'criteria' is missing" unless present_string?(criteria)
            messages << "'minimumLevel' must be one of: #{RISK_LEVELS.join(', ')}" unless valid_minimum_level?
          end
        end
        strong_memoize_attr :errors

        def merge_key
          [name, file_filters.uniq.sort]
        end

        def with_minimum_level(new_minimum_level)
          self.class.new(
            name: name,
            file_filters: file_filters,
            minimum_level: new_minimum_level,
            criteria: criteria,
            layer: layer,
            project_id: project_id,
            commit_sha: commit_sha
          )
        end

        def to_criteria_h
          {
            'name' => name,
            'fileFilters' => file_filters,
            'minimumLevel' => minimum_level,
            'criteria' => criteria
          }.compact
        end

        def apply_to?(path)
          return false unless valid?

          (include_patterns.empty? || match_any?(include_patterns, path)) &&
            !match_any?(exclude_patterns, path)
        end

        private

        def include_patterns
          file_filters.reject { |filter| filter.start_with?('!') }
        end
        strong_memoize_attr :include_patterns

        def exclude_patterns
          file_filters.filter_map { |filter| filter.delete_prefix('!') if filter.start_with?('!') }
        end
        strong_memoize_attr :exclude_patterns

        def match_any?(patterns, path)
          patterns.any? do |pattern|
            File.fnmatch?(pattern, path, File::FNM_PATHNAME | File::FNM_EXTGLOB | File::FNM_DOTMATCH)
          end
        end

        def file_filters_error
          return "'fileFilters' must be a list of glob patterns" unless file_filters.is_a?(Array) && file_filters.any?

          file_filters.lazy.filter_map { |pattern| pattern_error(pattern) }.first
        end

        def pattern_error(pattern)
          if !present_string?(pattern) || pattern.delete_prefix('!').blank?
            "'fileFilters' must be a list of glob patterns"
          elsif pattern.include?("\0")
            # File.fnmatch? raises ArgumentError for a pattern with a null byte.
            "'fileFilters' patterns cannot contain a null byte"
          elsif pattern.count('{') > MAX_BRACE_GROUPS
            "'fileFilters' patterns can have at most #{MAX_BRACE_GROUPS} brace groups"
          elsif pattern.count(',') > MAX_COMMAS
            "'fileFilters' patterns can have at most #{MAX_COMMAS} commas"
          end
        end

        def valid_minimum_level?
          minimum_level.nil? || RISK_LEVELS.include?(minimum_level)
        end

        def present_string?(value)
          value.is_a?(String) && value.present?
        end
      end
    end
  end
end
