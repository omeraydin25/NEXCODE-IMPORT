# frozen_string_literal: true

module Analytics
  module AggregationEngines
    module Support
      # Deployments per day, calculated like `Analytics::DoraMetricsAggregator`. Each row divides by the
      # calendar days its date buckets cover within the `date` filter, so a partial bucket at either end of
      # the range only counts its days in range. Without a date bucket, both filter bounds are required.
      class DeploymentFrequencyMetric < ::Gitlab::Analytics::Aggregation::ClickHouse::MetricDefinition
        DATE = :date

        def initialize(name = :deployment_frequency, type = :float, **kwargs)
          super(name, type, ->(_params) { Arel.sql('deployment_frequency') },
            if: ->(_params) { Arel.sql(DATE.to_s) }, **kwargs)
        end

        def to_outer_arel(context)
          inner_query = Arel::Table.new(context[:inner_query_name])
          # Dividing by NULL keeps an aggregate in the projection: a bare NULL would not
          # collapse the rows under GROUP BY ALL.
          days = days_in_row(context, inner_query[context.fetch(:local_secondary_alias)]) || Arel.sql('NULL')

          func('sum', [inner_query[context.fetch(:local_alias)]]) / days
        end

        private

        def days_in_row(context, date_column)
          plan = context.fetch(:query_plan)
          range = plan.filters.find { |filter| filter.definition.name == DATE }&.configuration&.dig(:values)
          buckets = plan.dimensions.select { |dimension| dimension.definition.name == DATE }

          return days_in_range(range) if buckets.empty?

          scope = context[:scope]
          starts = buckets.map { |bucket| bucket_start(context, bucket, date_column) }
          ends = buckets.zip(starts).map do |bucket, start|
            func('toDate', [Arel::Nodes::Grouping.new(
              Arel::Nodes::Addition.new(start, bucket.definition.bucket_interval(bucket.name => bucket.parameters))
            )])
          end

          starts << date_literal(scope, range.begin) if range&.begin
          ends << date_literal(scope, range.end.to_date + 1) if range&.end

          func('dateDiff', [Arel::Nodes.build_quoted('day'), greatest_or_least('greatest', starts),
            greatest_or_least('least', ends)])
        end

        def days_in_range(range)
          return unless range&.begin && range.end

          Arel::Nodes.build_quoted((range.end.to_date - range.begin.to_date).to_i + 1)
        end

        def bucket_start(context, bucket, date_column)
          # Buckets the metric's own date column like the dimension, so the start matches
          # the row's bucket without referencing the dimension's alias.
          bucket_context = context.merge(bucket.name => bucket.parameters, local_alias: date_column.name)

          func('toDate', [func('any', [bucket.definition.to_outer_arel(bucket_context)])])
        end

        def date_literal(scope, date)
          func('toDate', [scope.quote(date.to_date.iso8601)])
        end

        def greatest_or_least(name, values)
          values.one? ? values.first : func(name, values)
        end

        def func(name, args)
          Arel::Nodes::NamedFunction.new(name, args)
        end
      end
    end
  end
end
