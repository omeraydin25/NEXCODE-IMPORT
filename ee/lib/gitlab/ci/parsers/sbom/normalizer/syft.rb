# frozen_string_literal: true

module Gitlab
  module Ci
    module Parsers
      module Sbom
        class Normalizer
          # Reads what Syft and Grype record. Both write each location of a package in `syft:location:N:path`.
          class Syft < Format
            # Syft also writes supporting-evidence files as locations, with nothing that marks them, so only the first
            # location is read.
            LOCATION_PROPERTY = /\Asyft:location:0:path\z/

            def source_files(component_data)
              locations = Properties.values(component_data) { |name| name.match?(LOCATION_PROPERTY) }

              relative_paths(locations)
            end
          end
        end
      end
    end
  end
end
