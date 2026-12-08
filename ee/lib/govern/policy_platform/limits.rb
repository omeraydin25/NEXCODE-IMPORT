# frozen_string_literal: true

module Govern
  module PolicyPlatform
    # Limits from policy-platform spec S02.
    # Text limits count Unicode code points, as the platform does.
    module Limits
      DEFAULT_PAGE_SIZE = 20
      MAX_PAGE_SIZE = 100
      MAX_DESCRIPTION_LENGTH = 4096
      MAX_RULES = 5
    end
  end
end
