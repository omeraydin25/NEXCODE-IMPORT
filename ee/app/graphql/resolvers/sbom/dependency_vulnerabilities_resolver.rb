# frozen_string_literal: true

module Resolvers
  module Sbom
    class DependencyVulnerabilitiesResolver < BaseResolver
      include Gitlab::Graphql::Authorize::AuthorizeResource

      # Cursor positions go into OFFSET, which is a bigint.
      MAX_CURSOR_POSITION = (2**63) - 1

      Page = Struct.new(:offset, :limit, :has_next_page, :has_previous_page, :vulnerability_ids)

      # Offset cursors, like the array connection this field used before, for a page that was loaded.
      class PageConnection < ::Gitlab::Graphql::Pagination::ArrayConnection
        attr_reader :has_next_page, :has_previous_page

        def initialize(items, offset:, has_next_page:, has_previous_page:, **args)
          super(items, **args)
          @offset = offset
          @has_next_page = has_next_page
          @has_previous_page = has_previous_page
        end

        def cursor_for(item)
          encode((@offset + items.index(item) + 1).to_s)
        end

        private

        def load_nodes
          @nodes ||= items.compact
        end
      end

      type Types::VulnerabilityType.connection_type, null: true

      authorize :read_dependency
      authorizes_object!

      def resolve(first: nil, last: nil, after: nil, before: nil)
        return [] unless object

        page_args = { first: first, last: last, after: after, before: before }
        page_size = ::Gitlab::Graphql::Pagination::ArrayConnection.new([], **connection_args(page_args))
        positions = {
          first: page_size.first,
          last: page_size.last,
          after: decode_cursor(after),
          before: decode_cursor(before)
        }

        # Every caller in a batch shares the key, so the page arguments are the same for all of them.
        BatchLoader::GraphQL.for(object.id).batch(key: page_args) do |occurrence_ids, loader|
          pages = load_pages(occurrence_ids, **positions)
          vulnerabilities = ::Vulnerability.id_in(pages.values.flat_map(&:vulnerability_ids))
            .with_findings.index_by(&:id)

          pages.each do |occurrence_id, page|
            items = page.vulnerability_ids.map { |id| vulnerabilities[id] }

            loader.call(occurrence_id, PageConnection.new(items, offset: page.offset,
              has_next_page: page.has_next_page, has_previous_page: page.has_previous_page,
              **connection_args(page_args)))
          end
        end
      end

      private

      def load_pages(occurrence_ids, first:, last:, after:, before:)
        # Without `before` and `last` the page does not depend on the total, and one extra row shows a next page.
        return offset_pages(occurrence_ids, first: first, offset: after || 0) unless before || last

        totals = ::Sbom::OccurrencesVulnerability.vulnerability_counts_by_occurrence(occurrence_ids)
        pages = occurrence_ids.index_with do |id|
          page(totals.fetch(id, 0), first: first, last: last, after: after, before: before)
        end

        load_vulnerability_ids(pages.select { |_, page| page.limit > 0 }, totals)

        pages
      end

      def offset_pages(occurrence_ids, first:, offset:)
        rows = vulnerability_ids_by_occurrence(occurrence_ids, offset: offset, limit: first + 1)

        occurrence_ids.index_with do |id|
          ids = rows.fetch(id, [])
          Page.new(offset, first, ids.size > first, offset > 0, ids.first(first))
        end
      end

      def load_vulnerability_ids(pages, totals)
        tail, head = pages.partition { |id, page| page.offset + page.limit == totals[id] }

        # Pages that end at the last row have different offsets, so read them from the end.
        if tail.any?
          rows = vulnerability_ids_by_occurrence(tail.map(&:first), limit: tail.map { |_, page| page.limit }.max,
            reverse: true)
          tail.each { |id, page| page.vulnerability_ids = rows.fetch(id, []).max(page.limit).sort }
        end

        head.group_by { |_, page| [page.offset, page.limit] }.each do |(offset, limit), group|
          rows = vulnerability_ids_by_occurrence(group.map(&:first), offset: offset, limit: limit)
          group.each { |id, page| page.vulnerability_ids = rows.fetch(id, []) }
        end
      end

      # @note Mirrors the slice and page info of GraphQL::Pagination::ArrayConnection over `total` items.
      def page(total, first:, last:, after:, before:)
        start = (after || 0).clamp(0, total)
        stop = (before ? before - 1 : total).clamp(start, total)
        limit = stop - start

        has_previous_page = last ? limit > last : (after || 0) > 0
        has_next_page = before ? before <= total : first.present? && limit > first

        limit = [limit, first].min if first
        offset = start + [limit - (last || limit), 0].max
        limit = [limit, last].min if last

        Page.new(offset, limit, has_next_page, has_previous_page, [])
      end

      def vulnerability_ids_by_occurrence(occurrence_ids, limit:, offset: 0, reverse: false)
        ::Sbom::DependencyVulnerabilitiesFinder
          .new(occurrence_ids, limit: limit, offset: offset, reverse: reverse)
          .execute
          .group_by(&:sbom_occurrence_id)
          .transform_values { |rows| rows.map(&:vulnerability_id).sort }
      end

      def connection_args(page_args)
        { context: context, max_page_size: context.schema.default_max_page_size, **page_args }
      end

      def decode_cursor(cursor)
        return unless cursor

        position = Integer(context.schema.cursor_encoder.decode(cursor, nonce: true), 10)
        raise ArgumentError unless position.between?(0, MAX_CURSOR_POSITION)

        position
      rescue ArgumentError, TypeError
        raise ::Gitlab::Graphql::Errors::ArgumentError, 'Please provide a valid cursor'
      end
    end
  end
end
