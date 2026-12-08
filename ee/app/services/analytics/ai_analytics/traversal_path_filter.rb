# frozen_string_literal: true

module Analytics
  module AiAnalytics
    # Selects ClickHouse rows of the namespace and its descendants. Expects a `namespace` reader.
    module TraversalPathFilter
      private

      def traversal_path_filter
        Arel::Nodes::NamedFunction.new('startsWith', [
          Arel.sql('traversal_path'),
          Arel::Nodes.build_quoted(namespace.traversal_path(with_organization: true))
        ])
      end
    end
  end
end
