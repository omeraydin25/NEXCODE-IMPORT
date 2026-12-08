# frozen_string_literal: true

module PackageMetadata # rubocop:disable Gitlab/BoundedContexts -- Existing context, registered in https://gitlab.com/gitlab-org/gitlab/-/work_items/642128
  module API
    # A package range affected by a public security advisory.
    #
    # @!attribute purl_type [String] a key of Enums::Sbom.purl_types
    # @!attribute solution_text [String] the fix to show, from the solution or the fixed versions
    # @!attribute advisory [API::Advisory]
    class AffectedPackage < Data.define(:purl_type, :package_name, :affected_range, :distro_version,
      :solution_text, :advisory)
      # @param record [PackageMetadata::AffectedPackage] with its advisory loaded
      # @return [API::AffectedPackage]
      def self.from_record(record)
        new(
          purl_type: record.purl_type,
          package_name: record.package_name,
          affected_range: record.affected_range,
          distro_version: record.distro_version,
          solution_text: record.solution_text,
          advisory: Advisory.from_record(record.advisory)
        )
      end
    end
  end
end
