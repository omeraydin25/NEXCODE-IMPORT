# frozen_string_literal: true

module Analytics
  module AggregationEngines
    module Support
      # Builds the base scope of an engine for given projects, groups, org
      module BaseAggregationScope
        extend ActiveSupport::Concern

        included do
          class_attribute :scope_path_column, default: :traversal_path
          class_attribute :scope_user_column, default: :user_id
        end

        class_methods do
          # @param user_ids [Array<Integer>, nil] users to keep; nil adds no condition, an empty list selects no rows
          def prepare_base_aggregation_scope(objects, user_ids: nil)
            builder = ClickHouse::Client::QueryBuilder.new(table_name)

            conditions = Array.wrap(objects).map { |object| scope_condition(builder, object) }

            raise ArgumentError, 'at least one scope object is required' if conditions.empty?

            # A nil condition selects every row of the table.
            builder = builder.where(conditions.reduce(:or)) unless conditions.any?(&:nil?)
            return builder if user_ids.nil?

            condition = builder[scope_user_column].in(user_ids)
            deleted_marker = versioning_config&.dig(:deleted_marker)
            # Filters raw rows before dedup, letting delete rows through: Siphon writes them with only the key columns.
            condition = condition.or(builder[deleted_marker].eq(1)) if deleted_marker
            builder.where(condition)
          end

          private

          def scope_condition(builder, object)
            return if object.is_a?(::Organizations::Organization) && only_organization?(object)

            namespace = object.is_a?(::Project) ? object.project_namespace : object
            path = namespace.traversal_path(with_organization: true)

            builder.func('startsWith', [builder[scope_path_column], Arel::Nodes.build_quoted(path)])
          end

          def only_organization?(organization)
            !::Organizations::Organization.id_not_in(organization.id).exists?
          end
        end
      end
    end
  end
end
