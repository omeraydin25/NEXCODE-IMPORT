# frozen_string_literal: true

module EE
  module Mcp
    module Tools
      module Wikis
        module GetWikiPageTool
          extend ::Gitlab::Utils::Override

          private

          override :group_wikis_supported?
          def group_wikis_supported?
            true
          end
        end
      end
    end
  end
end
