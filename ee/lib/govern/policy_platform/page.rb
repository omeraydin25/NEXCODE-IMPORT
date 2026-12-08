# frozen_string_literal: true

module Govern
  module PolicyPlatform
    # One page of a cursor-paged list. next_page_token is nil on the last page.
    # Not Enumerable: that would put Enumerable#to_h ahead of Data#to_h.
    class Page < Data.define(:items, :next_page_token)
      def next_page?
        next_page_token.present?
      end
    end
  end
end
