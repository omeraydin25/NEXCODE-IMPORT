# frozen_string_literal: true

module Gitlab
  module Ci
    module Parsers
      module Sbom
        # Reads the components of a CycloneDX SBOM that no GitLab analyzer wrote, after the SBOM has passed
        # schema validation, and returns one entry for each package at each source file that declares it, or at the
        # default location when the SBOM records no file for the package. An entry holds the data of the component, the
        # source file it is listed at and the package manager that the SBOM records for it. An operating system
        # package, such as a `deb` package of an image, is installed and not declared by a source file, so it gets one
        # entry with no file and no package manager. A component typed `framework` is read as a library. One class for
        # each generator format reads what that generator records, and the normalizer asks every format the same
        # questions (see Format).
        class Normalizer
          DEFAULT_PATH = '3rd Party Input File Path Unknown'
          FRAMEWORK_TYPE = 'framework'
          LIBRARY_TYPE = 'library'

          Entry = Struct.new(:data, :path, :recorded_package_manager)

          # @note The default path names no file in the repository, so a location at it has no file to link to.
          # @param path [String, nil]
          # @return [Boolean]
          def self.default_path?(path)
            path == DEFAULT_PATH
          end

          def initialize(data)
            @data = data
            @formats = [Syft.new, Cdxgen.new, Trivy.new(data)].freeze
          end

          def entries
            components.flat_map { |component_data| entries_of(component_data) }
          end

          private

          attr_reader :data, :formats

          def entries_of(component_data)
            component = library_typed(component_data)
            return [Entry.new(component, nil, nil)] if operating_system_package?(component)

            recorded = recorded_package_manager(component)

            source_files(component).map { |path| Entry.new(component, path, recorded) }
          end

          # Some generators, such as cdxgen, type an ordinary library `framework`, and ingestion keeps only the
          # components typed `library`. The package URL checks of ingestion then decide what is ingested.
          def library_typed(component_data)
            return component_data unless component_data['type'] == FRAMEWORK_TYPE

            component_data.merge('type' => LIBRARY_TYPE)
          end

          def source_files(component_data)
            first_recorded { |format| format.source_files(component_data) } || [DEFAULT_PATH]
          end

          def recorded_package_manager(component_data)
            first_recorded { |format| format.package_manager(component_data) }
          end

          # Returns the first answer that a format records, in the order of the formats, or nil when no format
          # records one. A format records an answer when the block returns a present value for it.
          def first_recorded
            formats.each do |format|
              answer = yield(format)
              return answer if answer.present?
            end

            nil
          end

          # A package URL that cannot be parsed is not read as an operating system package. The parser then skips
          # the component and logs the reason.
          def operating_system_package?(component_data)
            return false unless component_data['purl']

            purl_type = ::Sbom::PackageUrl.parse(component_data['purl']).type

            ::Enums::Sbom.container_scanning_purl_type?(purl_type)
          rescue ::Sbom::PackageUrl::InvalidPackageUrl
            false
          end

          def components
            data['components'] || []
          end
        end
      end
    end
  end
end
