# frozen_string_literal: true

module Gitlab
  module Analytics
    module Aggregation
      module ClickHouse
        # Keeps rows whose column value is in the given list (`IN`). A `nil` value keeps rows where
        # the column is NULL, because `IN (NULL)` matches nothing.
        class ExactMatchFilter < FilterDefinition
          private

          def apply(query_builder, filter_config)
            condition = match_condition(column(query_builder), filter_config[:values])

            if merge_column?
              query_builder.having(condition)
            else
              query_builder.where(condition)
            end
          end

          def match_condition(column, values)
            values = Array.wrap(values)
            return column.in(values) unless values.include?(nil)

            values = values.compact
            values.empty? ? column.eq(nil) : column.in(values).or(column.eq(nil))
          end
        end
      end
    end
  end
end
