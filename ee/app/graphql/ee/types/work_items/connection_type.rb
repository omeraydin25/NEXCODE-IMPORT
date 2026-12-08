# frozen_string_literal: true

module EE
  module Types
    module WorkItems
      module ConnectionType
        extend ActiveSupport::Concern

        prepended do
          include ::Gitlab::Graphql::Authz::AuthorizeGranularToken

          # Same field class switch as `time_limited_count`: `experiment:` needs BaseField.
          field_class ::Types::BaseField
          field :time_limited_totals,
            ::Types::WorkItems::ConnectionTotalsType,
            null: true,
            experiment: { milestone: '19.7' },
            directives: granular_scope_directive(
              permissions: :read_work_item,
              boundaries: [
                { boundary: :parent, boundary_type: :project },
                { boundary: :parent, boundary_type: :group }
              ]
            ),
            description: 'Count and total weight of the collection, or `null` when they exceed the time limit.' do
            argument :limit, GraphQL::Types::Int,
              required: true,
              validates: {
                numericality: { greater_than: 0, less_than_or_equal_to: ::Types::LimitedCountableConnectionType::COUNT_LIMIT }
              },
              description: 'Maximum number of items to count and sum.'
          end
          field_class ::GraphQL::Schema::Field
        end

        def time_limited_totals(limit:)
          ApplicationRecord.with_fast_read_statement_timeout { totals(limit) } # rubocop:disable Performance/ActiveRecordSubtransactionMethods -- this is called outside a transaction
        rescue ActiveRecord::QueryCanceled => e # rubocop:disable Database/RescueQueryCanceled -- used with fast_read_statement_timeout so slow totals return null instead of failing the request
          ::Gitlab::ErrorTracking.log_exception(
            e,
            { Labkit::Fields::ADDITIONAL_DETAILS => 'work_item_connection_time_limited_totals' }
              .merge(count_parent_log_fields)
          )
          nil
        end

        private

        def weights_available?
          case object.parent
          when ::Namespace, ::Project then object.parent.licensed_feature_available?(:issue_weights)
          else false
          end
        end

        # rubocop:disable CodeReuse/ActiveRecord -- aggregates the connection's own relation
        def totals(limit)
          relation = object.items
          # Offset-paginated sorts wrap the relation in a SimpleDelegator, so check behaviour rather than class.
          return { count: count(limit: limit) } unless weights_available? && relation.respond_to?(:reselect)

          model = relation.model
          weights = relation.except(:offset, :limit, :order).reselect(model.arel_table[:weight])

          # One statement for both totals: the sum reads the same limit + 1 rows the limited count already reads.
          count, weight = model.unscoped.from(weights.limit(limit + 1), :limited_items)
            .pick(Arel.sql('COUNT(*)'), Arel.sql('COALESCE(SUM(weight), 0)'))

          { count: count, weight: (weight if count <= limit) }
        end
        # rubocop:enable CodeReuse/ActiveRecord
      end
    end
  end
end
