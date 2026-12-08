# frozen_string_literal: true

module ArtifactRegistry
  module Resources
    class DebianSigningKeys < SigningKeys
      # @note Returns nil when AR does not resolve the namespace.
      def debian_signing_keys(slug:, limit: nil, cursor: nil)
        guard_segments!(slug: slug)

        query = { limit: limit, cursor: cursor }.compact

        nil_on_missing(log: true, slug: slug) do
          response = user_request(:get, debian_signing_keys_path(slug), slug: slug, query: query)
          rows = signing_key_rows(response, slug: slug)
          cursors = link_cursors(response, slug: slug)

          Page.new(
            nodes: rows.map { |attributes| SigningKey.new(attributes) },
            next_cursor: cursors[:next],
            prev_cursor: cursors[:prev]
          )
        end
      end

      # @note Returns nil for a missing key or a malformed id.
      def debian_signing_key(slug:, id:)
        guard_segments!(slug: slug)
        return if malformed_deep_link?(id)

        nil_on_missing do
          response = user_request(:get, debian_signing_key_path(slug, id), slug: slug)

          signing_key(response, slug: slug)
        end
      end
    end
  end
end
