# frozen_string_literal: true

module Types
  module Repositories
    class TagEdge < Types::BaseEdge
      graphql_name 'TagEdge'

      # @note Matches the tags resolver's tag-name-based cursor format.
      #
      # @return [String] the Base64-encoded tag name
      def cursor
        Base64.strict_encode64(object.node.name)
      end
    end
  end
end
