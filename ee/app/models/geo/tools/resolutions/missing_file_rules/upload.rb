# frozen_string_literal: true

module Geo
  module Tools
    module Resolutions
      module MissingFileRules
        # The troubleshooting docs bless uploads as safe to delete wholesale.
        class Upload < Default
          def self.type_name
            'upload'
          end

          def self.model
            ::Upload
          end

          def self.enabled_by_default?
            true
          end
        end
      end
    end
  end
end
