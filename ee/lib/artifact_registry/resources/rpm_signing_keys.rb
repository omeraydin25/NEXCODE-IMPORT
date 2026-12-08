# frozen_string_literal: true

module ArtifactRegistry
  module Resources
    class RpmSigningKeys < SigningKeys
      # @param slug [String]
      # @param limit [Integer, nil]
      # @param cursor [String, nil]
      # @return [ArtifactRegistry::Page, nil] nil when AR does not resolve the namespace
      def rpm_signing_keys(slug:, limit: nil, cursor: nil)
        guard_segments!(slug: slug)

        query = { limit: limit, cursor: cursor }.compact

        nil_on_missing(log: true, slug: slug) do
          response = user_request(:get, rpm_signing_keys_path(slug), slug: slug, query: query)
          rows = signing_key_rows(response, slug: slug)
          cursors = link_cursors(response, slug: slug)

          Page.new(
            nodes: rows.map { |attributes| SigningKey.new(attributes) },
            next_cursor: cursors[:next],
            prev_cursor: cursors[:prev]
          )
        end
      end

      # @param slug [String]
      # @param id [String]
      # @return [ArtifactRegistry::SigningKey, nil] nil for a missing key or a malformed id
      def rpm_signing_key(slug:, id:)
        guard_segments!(slug: slug)
        return if malformed_deep_link?(id)

        nil_on_missing do
          response = user_request(:get, rpm_signing_key_path(slug, id), slug: slug)

          signing_key(response, slug: slug)
        end
      end

      # @param slug [String]
      # @param name [String]
      # @param algorithm [String, nil] one of ALGORITHMS; AR picks rsa3072 when nil
      # @return [ArtifactRegistry::SigningKey]
      # @note A POST is never retried, so a lost 201 leaves a key the caller did not see.
      def create_rpm_signing_key(slug:, name:, algorithm: nil)
        guard_segments!(slug: slug)
        guard_present!(name: name)

        if algorithm && ALGORITHMS.exclude?(algorithm)
          raise ArgumentError, "algorithm must be one of: #{ALGORITHMS.join(', ')}"
        end

        body = { name: name, algorithm: algorithm }.compact
        response = user_request(:post, rpm_signing_keys_path(slug), slug: slug, body: body)

        raise_unexpected_success(response, slug: slug) unless response.status == 201

        signing_key(response, slug: slug)
      end

      # @param slug [String]
      # @param id [String]
      # @return [ArtifactRegistry::SigningKey]
      def set_default_rpm_signing_key(slug:, id:)
        guard_segments!(slug: slug, id: id)

        response = user_request(:patch, rpm_signing_key_path(slug, id), slug: slug, body: { default: true })

        raise_unexpected_success(response, slug: slug) unless response.status == 200

        signing_key(response, slug: slug)
      end

      # @param slug [String]
      # @param id [String]
      # @return [Boolean] false on AR's 404 not_found, so a repeated delete still succeeds. AR answers that 404
      #   for a missing key and also for a namespace it does not resolve, with rpm-hosted off, or that the caller
      #   cannot read. Nothing is deleted in any of these.
      def delete_rpm_signing_key(slug:, id:)
        guard_segments!(slug: slug, id: id)

        response = user_request(:delete, rpm_signing_key_path(slug, id), slug: slug)

        raise_unexpected_success(response, slug: slug) unless response.status == 204

        true
      rescue ApiError => e
        return false if e.status == 404 && e.code == 'not_found'

        raise
      end
    end
  end
end
