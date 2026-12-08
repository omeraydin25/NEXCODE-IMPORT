# frozen_string_literal: true

module Gitlab
  module Ci
    module Parsers
      module Sbom
        class Normalizer
          module PackageManager
            # The package manager of a package URL type. The types of operating system packages (`apk`, `deb`,
            # `rpm`, `cbl-mariner`, `wolfi`) have no default.
            PURL_TYPE_PACKAGE_MANAGERS = {
              'pypi' => 'pip',
              'npm' => 'npm',
              'maven' => 'maven',
              'composer' => 'composer',
              'conan' => 'conan',
              'gem' => 'bundler',
              'golang' => 'go',
              'nuget' => 'nuget',
              'cargo' => 'cargo',
              'pub' => 'pub',
              'conda' => 'conda',
              'swift' => 'swift'
            }.freeze

            def self.for(purl_type:, recorded:)
              recorded || PURL_TYPE_PACKAGE_MANAGERS[purl_type]
            end
          end
        end
      end
    end
  end
end
