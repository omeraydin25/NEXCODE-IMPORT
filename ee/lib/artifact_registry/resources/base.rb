# frozen_string_literal: true

module ArtifactRegistry
  module Resources
    class Base
      include Errors
      include Paths
      include Guards

      PAGINATION_RELS = %i[next prev].freeze

      def initialize(transport:, reporting:)
        @transport = transport
        @reporting = reporting
      end

      private

      delegate :user_request, :service_request, to: :@transport, private: true
      delegate :log_error, :raise_terminal, to: :@reporting, private: true

      # Reports a 404 as an absence rather than raising. Pass log: true where an unresolvable path is
      # not an ordinary outcome for the caller, so the drift behind it stays diagnosable.
      def nil_on_missing(log: false, **log_context)
        yield
      rescue ApiError => e
        raise unless e.status == 404

        log_error(e, **log_context) if log

        nil
      end

      def success_body(response, expected:, **attribution)
        body = response.body
        return body if body.is_a?(expected)

        raise_unexpected_success(response, **attribution)
      end

      def list_rows(response, slug:)
        attributes_list = success_body(response, expected: Array, slug: slug)
        raise_unexpected_success(response, slug: slug) unless attributes_list.all?(Hash)

        attributes_list
      end

      # The envelope key is always an array, `[]` when empty. A missing key, a value that is not an array and a
      # row that is not an object all share body_class: Hash, so list_class is what tells them apart.
      def enveloped_list(response, key, **attribution)
        list = success_body(response, expected: Hash, **attribution)[key]
        return list if list.is_a?(Array) && list.all?(Hash)

        raise_unexpected_success(response, **attribution, list_class: list.class.name)
      end

      def blank_required_keys?(attributes, *required_keys)
        required_keys.any? { |key| attributes[key].blank? }
      end

      def non_negative_integer?(value)
        value.is_a?(Integer) && value >= 0
      end

      # Refuses only a body missing an expected key, not one whose value is null: a present key
      # passes through so the reader, not this guard, decides what a null value means.
      def missing_expected_keys?(attributes, *expected_keys)
        expected_keys.any? { |key| !attributes.key?(key) }
      end

      def permissions_query(include_permissions)
        include_permissions ? { include_permissions: true } : {}
      end

      def verdicts(permissions, scope:, read:, slug:, requested:)
        return unless requested
        return Permissions::Verdicts.absent(scope: scope, read: read, slug: slug) unless permissions.is_a?(Hash)

        Permissions::Verdicts.new(permissions, scope: scope, read: read, slug: slug)
      end

      # @note Pass the relations from {#link_relations} when the caller reads them too, so the header
      #   is parsed and logged once.
      def link_cursors(response, slug:, links: link_relations(response, slug: slug))
        PAGINATION_RELS.index_with { |direction| link_cursor(links.dig(direction, :uri), direction, slug: slug) }
      end

      # @note Only the double-quoted rels LinkHeaderParser reads are returned, each with its :uri.
      def link_relations(response, slug:)
        header = response.headers['Link']
        # One entry at a time: a malformed URI in one entry must not refuse the other entries of the
        # same header, so each entry is parsed on its own and only the malformed one is dropped.
        links = header.to_s.split(',').each_with_object({}) do |entry, parsed|
          parsed.merge!(Gitlab::Utils::LinkHeaderParser.new(entry).parse)
        rescue URI::InvalidURIError => e
          log_error(e, slug: slug)
        end

        # Reading the header rather than each URI keeps the last page quiet: it still carries rel="prev".
        if header.present? && !links.keys.intersect?(PAGINATION_RELS)
          log_error(Error.new('Artifact Registry Link header yielded no usable rels'), slug: slug)
        end

        links
      end

      def link_cursor(uri, direction, slug:)
        return unless uri

        cursor = Rack::Utils.parse_query(uri.query)['cursor']
        return cursor if cursor.present?

        log_error(Error.new("Artifact Registry #{direction} link carries no cursor"), slug: slug)
        nil
      end

      def raise_unexpected_success(response, **attribution)
        raise_terminal(
          UnavailableError,
          'Artifact Registry returned an unexpected success response',
          response.env&.method,
          status: response.status,
          body_class: response.body.class.name,
          **attribution
        )
      end
    end
  end
end
