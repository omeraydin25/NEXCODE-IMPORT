# frozen_string_literal: true

module Gitlab
  module WorkItems
    # Shared by the GraphQL and REST APIs so both resolve relative dates to the same day boundary.
    module RelativeDateFilters
      KEYS = %i[
        created_after created_before updated_after updated_before closed_after closed_before due_after due_before
      ].freeze
      # `issues.due_date` is a date column, so these resolve to a Date instead of a midnight timestamp.
      DATE_ONLY_KEYS = %i[due_after due_before].freeze

      class ConflictError < StandardError
        attr_reader :key

        def initialize(key)
          @key = key

          super("#{key} is set as both a relative and an absolute filter")
        end
      end

      def self.conflicting_key(relative_filters, absolute_filters)
        KEYS.find { |key| relative_filters[key].present? && absolute_filters[key].present? }
      end

      # @note Safe to call more than once, because it removes `relative_date_filters` from `params`.
      def self.apply!(params)
        relative_filters = params.delete(:relative_date_filters)
        return params if relative_filters.blank?

        conflicting_key = conflicting_key(relative_filters, params)
        raise ConflictError, conflicting_key if conflicting_key

        relative_filters.slice(*KEYS).each do |key, relative_date|
          next if relative_date.blank?

          date = ::Gitlab::RelativeDate.to_date(amount: relative_date[:amount], unit: relative_date[:unit])
          params[key] = DATE_ONLY_KEYS.include?(key) ? date : date.in_time_zone
        end

        params
      end
    end
  end
end
