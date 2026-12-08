# frozen_string_literal: true

module Geo
  module Tools
    module Resolutions
      module MissingFileRules
        # The troubleshooting docs bless job artifacts as safe to delete wholesale.
        class JobArtifact < Default
          def self.type_name
            'job_artifact'
          end

          def self.model
            ::Ci::JobArtifact
          end

          def self.enabled_by_default?
            true
          end
        end
      end
    end
  end
end
