# frozen_string_literal: true

module ArtifactRegistry
  # A selection field, which reads up to 1,000 rows over up to ten Artifact Registry reads.
  module ResolvesSelection
    extend ActiveSupport::Concern

    # A connection's cost grows by its child cost for each 100 rows; a selection returns up to 1,000.
    COMPLEXITY_MULTIPLIER = 10

    # Held per HTTP request and shared by every selection field, rather than with FieldCallCount, which
    # keys on the field and the operation: aliases and a multiplex would each get their own selection.
    READ_KEY = :artifact_registry_selection_read

    class_methods do
      # @param args [Hash] the field arguments
      # @param child_complexity [Integer] the cost of the fields selected under the selection
      # @return [Integer]
      def resolver_complexity(args, child_complexity:)
        super + (child_complexity * COMPLEXITY_MULTIPLIER)
      end
    end

    private

    # @note Spent before the first read, so a selection whose read fails still counts against the request.
    # @return [void]
    def spend_selection_budget!
      if ::Gitlab::SafeRequestStore[READ_KEY]
        raise ::Gitlab::Graphql::Errors::LimitError,
          'A version or manifest selection can be requested only once per HTTP request.'
      end

      ::Gitlab::SafeRequestStore[READ_KEY] = true

      nil
    end
  end
end
