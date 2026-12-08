# frozen_string_literal: true

module ArtifactRegistry
  # The first rows of a version or manifest list, read for a bulk delete.
  class Selection
    attr_reader :nodes, :has_more

    # @param nodes [Array<ArtifactRegistry::Version, ArtifactRegistry::Manifest>] the rows, in the list's order
    # @param has_more [Boolean] whether more rows match than nodes holds
    def initialize(nodes:, has_more:)
      @nodes = Array(nodes)
      @has_more = has_more
    end
  end
end
