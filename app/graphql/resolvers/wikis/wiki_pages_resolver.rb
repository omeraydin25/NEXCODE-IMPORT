# frozen_string_literal: true

module Resolvers
  module Wikis
    class WikiPagesResolver < BaseResolver
      description 'List wiki pages for a container.'

      authorizes_object!
      authorize :read_wiki

      calls_gitaly!

      extras [:lookahead]

      type Types::Wikis::WikiPageType.connection_type, null: true

      TEMPLATES_PREFIX = "#{::Wiki::TEMPLATES_DIR}/".freeze
      UPLOADS_PREFIX = "#{::Wikis::CreateAttachmentService::ATTACHMENT_PATH}/".freeze
      DEFAULT_FILTER = 'all'
      FULL_LIST_COMPLEXITY = 50
      # Each result page reads at most this many entries per directory for the last commits.
      # Pages further into a directory look up their last commit on their own.
      LAST_COMMITS_WINDOW = 100

      argument :sort, Types::Wikis::WikiPageSortEnum,
        required: false,
        default_value: ::Wiki::DIRECTION_ASC,
        validates: { allow_null: false },
        description: 'Sort order of the wiki pages.'

      argument :filter, Types::Wikis::WikiPageFilterEnum,
        required: false,
        default_value: DEFAULT_FILTER,
        validates: { allow_null: false },
        description: 'Filter wiki pages by directory. Matches the wiki Pages and Templates lists.'

      def self.selection_complexity(args, lookahead)
        sort = args.fetch(:sort, ::Wiki::DIRECTION_ASC)
        filter = args.fetch(:filter, DEFAULT_FILTER)

        full_list?(sort, filter, lookahead) ? FULL_LIST_COMPLEXITY : 0
      end

      def self.full_list?(sort, filter, lookahead)
        sort != ::Wiki::DIRECTION_ASC || filter != DEFAULT_FILTER || lookahead.selects?(:count)
      end

      def resolve(sort:, filter:, lookahead:, **args)
        wiki = Wiki.for_container(object, current_user)
        return empty_result(total_count: 0) unless wiki.repository_exists?

        limit = page_size(args[:first])
        offset = decode_cursor(args[:after])

        # `list_pages` treats `limit: 0` as unlimited at Gitaly, so bail out instead of
        # re-introducing the full fetch when no positive page size is requested.
        return empty_result(total_count: lazy_count(wiki, sort, filter)) if limit <= 0

        # Fetch one extra "probe" row so we can tell a full final page from a full page with
        # more behind it. `size == limit` cannot distinguish them (no backend cursor here),
        # which would emit a phantom cursor and cost the consumer an empty Gitaly round-trip
        # at every exact multiple of `limit`. `list_pages` only trims when its limit is > 0,
        # so `limit + 1` fetches the probe row; `pages.first(limit)` drops it from the result.
        pages, total_count = list_pages(wiki, sort, filter, lookahead, limit: limit + 1, offset: offset)

        has_next_page = pages.size > limit
        end_cursor = encode_cursor(offset + limit) if has_next_page

        listed_pages = pages.first(limit)
        last_versions = wiki.last_commits_for_pages(listed_pages, window: LAST_COMMITS_WINDOW)

        metas = listed_pages.filter_map do |page|
          last_version = last_versions[page.path]
          page.last_version = last_version if last_version
          meta = page.find_or_create_meta
          meta&.last_version = page.last_version

          meta
        end

        Gitlab::Graphql::ExternallyPaginatedArray.new(
          nil, end_cursor, *metas, has_next_page: has_next_page, total_count: total_count
        )
      end

      private

      def lazy_count(wiki, direction, filter)
        total_count = nil

        -> { total_count ||= filter_pages(wiki.list_pages(direction: direction), filter).size }
      end

      def list_pages(wiki, direction, filter, lookahead, limit:, offset:)
        unless self.class.full_list?(direction, filter, lookahead)
          return [wiki.list_pages(limit: limit, offset: offset), nil]
        end

        pages = filter_pages(wiki.list_pages(direction: direction), filter)

        [pages.drop(offset).first(limit), pages.size]
      end

      def filter_pages(pages, filter)
        case filter
        when 'pages'
          pages.reject { |page| page.slug.start_with?(TEMPLATES_PREFIX, UPLOADS_PREFIX) }
        when 'templates'
          pages.select { |page| page.slug.start_with?(TEMPLATES_PREFIX) }
        else
          pages
        end
      end

      # Most restrictive of the requested page size, the field's max page size and the
      # schema default. Mirrors Resolvers::Repositories::CommitsResolver#compute_limit.
      def page_size(first)
        [first, field.max_page_size || context.schema.default_max_page_size].compact.min # rubocop:disable Graphql/Descriptions -- false positive on `field`
      end

      def encode_cursor(offset)
        Base64.strict_encode64(offset.to_s)
      end

      def decode_cursor(cursor)
        return 0 if cursor.blank?

        # Floor at 0 so a hand-crafted cursor decoding to a negative integer can't flow
        # through to `list_pages(offset:)` and on to Gitaly.
        [Integer(Base64.strict_decode64(cursor), 10), 0].max
      rescue ArgumentError, TypeError
        raise Gitlab::Graphql::Errors::ArgumentError, 'Invalid pagination cursor'
      end

      def empty_result(total_count:)
        Gitlab::Graphql::ExternallyPaginatedArray.new(nil, nil, has_next_page: false, total_count: total_count)
      end
    end
  end
end
