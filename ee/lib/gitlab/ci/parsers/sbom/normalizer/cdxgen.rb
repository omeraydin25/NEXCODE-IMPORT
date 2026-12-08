# frozen_string_literal: true

module Gitlab
  module Ci
    module Parsers
      module Sbom
        class Normalizer
          # Reads what cdxgen records. It writes each manifest or lockfile that declares a package in a property of
          # its own.
          class Cdxgen < Format
            # `internal:SrcFile` in version 13 and `SrcFile` in version 12.
            SOURCE_FILE_PROPERTY = /\A(?:internal:)?SrcFile\z/

            # @param component_data [Hash] a component of the SBOM
            # @return [Array<String>] the relative paths of the files that declare the package, each once, in the
            #   order of the component
            def source_files(component_data)
              files = Properties.values(component_data) { |name| name.match?(SOURCE_FILE_PROPERTY) }

              relative_paths(files)
            end
          end
        end
      end
    end
  end
end
