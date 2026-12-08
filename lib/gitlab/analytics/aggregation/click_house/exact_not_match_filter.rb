# frozen_string_literal: true

module Gitlab
  module Analytics
    module Aggregation
      module ClickHouse
        # Excludes rows whose column value is in the given list (`NOT IN`).
        #
        # Two consequences are easy to miss:
        #
        # - Rows where the column is NULL are excluded as well, because `NULL NOT IN (...)` is NULL
        #   and both `WHERE` and `HAVING` treat that as false. A nullable column therefore returns
        #   only the rows that have a value.
        # - An empty value list matches every row. A formatter that discards unrecognized input
        #   would turn the filter into a no-op, so pair such a formatter with `in:`.
        #
        # A `nil` value excludes rows where the column is NULL (`IS NOT NULL`), so `[nil]` on its
        # own keeps every row that has a value.
        class ExactNotMatchFilter < FilterDefinition
          def identifier
            :"#{name}_not"
          end

          private

          def apply(query_builder, filter_config)
            condition = not_match_condition(column(query_builder), filter_config[:values])

            if merge_column?
              query_builder.having(condition)
            else
              query_builder.where(condition)
            end
          end

          def not_match_condition(column, values)
            values = Array.wrap(values)
            return column.not_in(values) unless values.include?(nil)

            values = values.compact
            values.empty? ? column.not_eq(nil) : column.not_in(values).and(column.not_eq(nil))
          end
        end
      end
    end
  end
end
