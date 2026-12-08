# frozen_string_literal: true

module Workforce
  module Sync
    # Chooses one external identifier from several, independent of the order the source returns them,
    # so repeated runs on the same data write the same result.
    module ExternalIds
      NUMERIC = /\A\d+\z/

      module_function

      # @note Used for a workforce unit with several managers.
      # @param ids [Array<String>]
      # @return [String, nil]
      def lowest(ids)
        sorted(ids).first
      end

      # @note Used when several people claim the same GitLab user.
      # @param ids [Array<String>]
      # @return [String, nil]
      def highest(ids)
        sorted(ids).last
      end

      # @note Numeric order when every identifier is all digits, string order otherwise, so `C-200001`
      #   sorts above `100001`.
      # @param ids [Array<String>]
      # @return [Array<String>]
      def sorted(ids)
        ids = ids.uniq
        return ids.sort unless ids.all?(NUMERIC)

        ids.sort_by { |id| [id.to_i, id] }
      end
    end
  end
end
