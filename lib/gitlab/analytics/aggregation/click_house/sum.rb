# frozen_string_literal: true

module Gitlab
  module Analytics
    module Aggregation
      module ClickHouse
        class Sum < MetricDefinition
          def initialize(name, type = :float, expression = nil, **kwargs)
            super
          end

          def identifier
            dotted_name? ? name : :"#{name}_sum"
          end

          def to_outer_arel(context)
            inner_column = Arel::Table.new(context[:inner_query_name])[context.fetch(:local_alias, name)]
            secondary_alias = context[:local_secondary_alias]
            return Arel::Nodes::NamedFunction.new('sum', [inner_column]) unless secondary_alias

            inner_condition_column = Arel::Table.new(context[:inner_query_name])[secondary_alias]
            Arel::Nodes::NamedFunction.new('sumIf', [inner_column, inner_condition_column.eq(1)])
          end
        end
      end
    end
  end
end
