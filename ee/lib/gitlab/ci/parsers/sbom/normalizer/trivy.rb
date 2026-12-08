# frozen_string_literal: true

module Gitlab
  module Ci
    module Parsers
      module Sbom
        class Normalizer
          # Reads what Trivy records. It adds a component for each manifest it scanned, named after the manifest, and
          # lists the packages of the manifest as its dependencies. It sets no path on such a package.
          class Trivy < Format
            CLASS_PROPERTY = 'aquasecurity:trivy:Class'
            MANIFEST_CLASS = 'lang-pkgs'

            # Trivy records the location of a package that it found as an installed file, such as a jar or a
            # `package.json` under `node_modules`, in this property. This is usually the case in a scan of a
            # container image.
            FILE_PATH_PROPERTY = 'aquasecurity:trivy:FilePath'

            PKG_TYPE_PROPERTY = 'aquasecurity:trivy:PkgType'

            def initialize(data)
              manifests = Array(data['components']).select { |component_data| manifest?(component_data) }
              dependencies = dependencies_by_ref(data)

              @manifest_names_by_ref = names_by_ref(manifests, dependencies).freeze
            end

            # @note The installed file is where Trivy found the package, so it wins over a manifest that reaches it.
            def source_files(component_data)
              installed_file_paths(component_data).presence || manifest_names(component_data)
            end

            def package_manager(component_data)
              pkg_type = Properties.values(component_data) { |name| name == PKG_TYPE_PROPERTY }.first

              ::Enums::Sbom.package_manager_from_trivy_pkg_type(pkg_type)
            end

            private

            attr_reader :manifest_names_by_ref

            def installed_file_paths(component_data)
              paths = Properties.values(component_data) { |name| name == FILE_PATH_PROPERTY }

              relative_paths(paths)
            end

            def manifest_names(component_data)
              manifest_names_by_ref.fetch(component_data['bom-ref'], [])
            end

            # @note The Trivy class `lang-pkgs` leaves out an operating system component of an image scan, which
            #   depends on every operating system package.
            def manifest?(component_data)
              component_data['type'] == 'application' &&
                component_data['purl'].blank? &&
                component_data['name'].present? &&
                Properties.values(component_data) { |name| name == CLASS_PROPERTY }.include?(MANIFEST_CLASS)
            end

            def dependencies_by_ref(data)
              Array(data['dependencies']).to_h do |dependency|
                [dependency['ref'], Array(dependency['dependsOn'])]
              end
            end

            # @note Trivy lists only the direct packages under a manifest, so the walk follows the edges to list the
            #   transitive ones at it too.
            def names_by_ref(manifests, dependencies)
              ref_name_pairs = manifests.flat_map { |manifest| ref_name_pairs_of(manifest, dependencies) }
              pairs_by_ref = ref_name_pairs.group_by(&:first)

              pairs_by_ref.transform_values { |pairs| pairs.map(&:last).uniq.freeze }
            end

            def ref_name_pairs_of(manifest, dependencies)
              reachable_refs(manifest['bom-ref'], dependencies).map { |ref| [ref, manifest['name']] }
            end

            # @note Each ref is followed once, so a cycle ends the walk.
            def reachable_refs(start_ref, dependencies)
              reached = Set.new
              frontier = dependencies.fetch(start_ref, [])

              until frontier.empty?
                reached.merge(frontier)
                frontier = next_frontier(frontier, reached, dependencies)
              end

              reached
            end

            def next_frontier(frontier, reached, dependencies)
              children = frontier.flat_map { |ref| dependencies.fetch(ref, []) }.uniq

              children.reject { |ref| reached.include?(ref) }
            end
          end
        end
      end
    end
  end
end
