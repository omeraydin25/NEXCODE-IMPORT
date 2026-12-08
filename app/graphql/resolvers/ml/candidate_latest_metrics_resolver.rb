# frozen_string_literal: true

module Resolvers
  module Ml
    class CandidateLatestMetricsResolver < Resolvers::BaseResolver
      type ::Types::Ml::CandidateLatestMetricType.connection_type, null: false

      def resolve(first: nil, after: nil)
        limit = [first, ::Types::Ml::CandidateType::LATEST_METRICS_PAGE_SIZE].compact.min
        return empty_page if limit <= 0 || Feature.disabled?(:ml_candidate_metrics_pagination, object.project)

        metrics = ::Ml::CandidateMetric
          .latest_by_name(object.id, limit: limit + 1, after_name: decode_cursor(after)).to_a
        has_next_page = metrics.size > limit
        metrics = metrics.first(limit)
        end_cursor = Base64.strict_encode64(metrics.last.name) if has_next_page

        Gitlab::Graphql::ExternallyPaginatedArray.new(nil, end_cursor, *metrics, has_next_page: has_next_page)
      end

      private

      def empty_page
        Gitlab::Graphql::ExternallyPaginatedArray.new(nil, nil, has_next_page: false)
      end

      def decode_cursor(cursor)
        return if cursor.blank?

        name = Base64.strict_decode64(cursor).force_encoding(Encoding::UTF_8)
        raise ArgumentError unless name.valid_encoding? && name.exclude?("\0")

        name
      rescue ArgumentError
        raise Gitlab::Graphql::Errors::ArgumentError, 'Please provide a valid cursor'
      end
    end
  end
end
