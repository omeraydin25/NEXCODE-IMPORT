# frozen_string_literal: true

module ArtifactRegistry
  module Resources
    class SigningKeys < Base
      ALGORITHMS = %w[rsa3072 rsa4096].freeze
      REQUIRED_KEYS = %w[id name algorithm fingerprint public_key].freeze

      private

      def signing_key(response, slug:)
        attributes = success_body(response, expected: Hash, slug: slug)

        raise_unexpected_success(response, slug: slug) if malformed_signing_key?(attributes)

        SigningKey.new(attributes)
      end

      def signing_key_rows(response, slug:)
        rows = enveloped_list(response, 'signing_keys', slug: slug)

        if rows.any? { |row| malformed_signing_key?(row) }
          raise_unexpected_success(response, slug: slug, list_class: rows.class.name)
        end

        rows
      end

      # @note GraphQL key types read these as non-null (only RPM exposes public_key; Debian requires it to share the
      #   contract) and algorithm as an enum of ALGORITHMS; AR keeps repositories_count >= 0. A breaking row fails
      #   here, not in GraphQL. A count above the GraphQL Int maximum still passes; real counts never reach it.
      def malformed_signing_key?(attributes)
        blank_required_keys?(attributes, *REQUIRED_KEYS) ||
          ALGORITHMS.exclude?(attributes['algorithm']) ||
          [true, false].exclude?(attributes['default']) ||
          !non_negative_integer?(attributes['repositories_count'])
      end
    end
  end
end
