# frozen_string_literal: true

module ArtifactRegistry
  module Formats
    Format = Data.define(:name, :collection, :package_class, :file_class, :version_statistics)

    REGISTRY = [
      Format.new(name: 'maven', collection: 'packages', package_class: MavenPackage, file_class: MavenFile,
        version_statistics: true),
      Format.new(name: 'npm', collection: 'packages', package_class: NpmPackage, file_class: NpmFile,
        version_statistics: true),
      Format.new(name: 'debian', collection: 'packages', package_class: DebianPackage, file_class: nil,
        version_statistics: false),
      Format.new(name: 'rpm', collection: 'packages', package_class: RpmPackage, file_class: nil,
        version_statistics: false),
      Format.new(name: 'go', collection: 'packages', package_class: GoPackage, file_class: nil,
        version_statistics: true),
      Format.new(name: 'docker', collection: 'images', package_class: nil, file_class: nil,
        version_statistics: false),
      Format.new(name: 'oci', collection: 'images', package_class: nil, file_class: nil,
        version_statistics: false)
    ].index_by(&:name).freeze

    PACKAGE_FORMATS = REGISTRY.values.select { |format| format.collection == 'packages' }.map(&:name).freeze
    IMAGE_FORMATS = REGISTRY.values.select { |format| format.collection == 'images' }.map(&:name).freeze
    FILE_FORMATS = REGISTRY.values.select(&:file_class).map(&:name).freeze
    VERSION_STATISTICS_FORMATS = REGISTRY.values.select(&:version_statistics).map(&:name).freeze
    ARTIFACT_FORMATS = (PACKAGE_FORMATS + IMAGE_FORMATS).freeze

    class << self
      def package_class(format)
        fetch(format, PACKAGE_FORMATS, :package_class)
      end

      def file_class(format)
        fetch(format, PACKAGE_FORMATS, :file_class)
      end

      def collection(format)
        fetch(format, ARTIFACT_FORMATS, :collection)
      end

      private

      def fetch(format, allowed, attribute)
        raise ArgumentError, "format must be one of: #{allowed.join(', ')}" unless allowed.include?(format)

        REGISTRY[format].to_h[attribute] || raise(ArgumentError, "format #{format} has no #{attribute}")
      end
    end
  end
end
