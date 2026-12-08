# frozen_string_literal: true

module ArtifactRegistry
  # The fields of a selection read for a bulk delete: the rows selected and whether more match.
  module ExposesSelection
    extend ActiveSupport::Concern

    class_methods do
      # @param noun [String] the plural noun the selection holds, for the field descriptions
      # @param node_type [Class] the list's own element type
      # @param milestone [String] the milestone the fields ship in
      # @return [void]
      def exposes_selection(noun:, node_type:, milestone:)
        field :nodes, [node_type],
          null: false,
          experiment: { milestone: milestone },
          description: "#{noun.capitalize} selected, in the list's order under the sort. At most 1,000."

        field :has_more, GraphQL::Types::Boolean,
          null: false,
          experiment: { milestone: milestone },
          description: "Indicates more #{noun} match than `nodes` holds."

        nil
      end
    end
  end
end
