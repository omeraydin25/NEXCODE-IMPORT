# frozen_string_literal: true

module Gitlab
  module Ci
    module Parsers
      module Sbom
        class Normalizer
          # The questions that the normalizer asks every format about a component, each with the answer of a format
          # whose generator records nothing for it. A format overrides the questions that its generator records an
          # answer for, so the normalizer asks every format in the same way.
          class Format
            # @note A generator that records none gets no file, and the normalizer then asks the next format.
            def source_files(_component_data)
              []
            end

            # @note A generator that records none gets nil, and the normalizer then asks the next format.
            def package_manager(_component_data)
              nil
            end

            private

            # @note The GitLab DS analyzer writes relative paths, without a leading slash.
            def relative_paths(paths)
              paths.map { |path| path.delete_prefix('/') }.compact_blank.uniq
            end
          end
        end
      end
    end
  end
end
