# frozen_string_literal: true

module Mcp
  module Tools
    module Concerns
      module Constants
        # Deprecated: use Versionable::VERSIONS. Remove in https://gitlab.com/gitlab-org/gitlab/-/work_items/637260.
        VERSIONS = Versionable::VERSIONS

        MARKDOWN_TEXT_MAX_LENGTH = 1_048_576
      end
    end
  end
end
