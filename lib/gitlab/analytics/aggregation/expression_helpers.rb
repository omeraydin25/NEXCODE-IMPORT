# frozen_string_literal: true

module Gitlab
  module Analytics
    module Aggregation
      # Helpers that build SQL expressions as Arel nodes. Available in `transient`
      # blocks and in `dimensions`, `metrics` and `filters` blocks.
      module ExpressionHelpers
        # @return [Arel::Nodes::SqlLiteral] SQL fragment, inserted as is
        def sql(...)
          Arel.sql(...)
        end

        # @param column [String] column name or SQL expression, inserted unquoted
        # @param values [Array, nil] nil when an optional parameter is not given
        # @return [Arel::Nodes::In, Arel::Nodes::False] `column IN (values)`, or `FALSE` when `values` is blank
        def in_condition(column, values)
          return Arel::Nodes::False.new if values.blank?

          sql(column).in(values)
        end

        # @param name [String] function name, inserted unquoted
        # @param args [Array<Arel::Nodes::Node, Arel::Nodes::SqlLiteral>] function arguments
        # @return [Arel::Nodes::NamedFunction] `name(args)`
        def func(name, args)
          Arel::Nodes::NamedFunction.new(name, args)
        end

        # @param value [Object] value to quote, nil for `NULL`
        # @return [Arel::Nodes::Node] quoted value
        def quote(value)
          Arel::Nodes.build_quoted(value)
        end
      end
    end
  end
end
