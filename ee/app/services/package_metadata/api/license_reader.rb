# frozen_string_literal: true

module PackageMetadata # rubocop:disable Gitlab/BoundedContexts -- Existing context, registered in https://gitlab.com/gitlab-org/gitlab/-/work_items/642128
  module API
    # Reads package licenses for license scanning. Keep one reader per scan: it loads the small
    # pm_licenses table once, on the first package that has licenses.
    class LicenseReader
      include Gitlab::Utils::StrongMemoize

      LICENSES_BATCH_SIZE = 500

      # @param components [Array<#purl_type, #name>]
      # @return [Array<API::Package>] the packages found, one per purl type and name
      def packages_for(components)
        ::PackageMetadata::Package.packages_for(components: components).map { |record| Package.new(record, self) }
      end

      # @param license_ids [Array<Integer>]
      # @return [API::LicenseSet, nil]
      def license_set(license_ids)
        return if license_ids.blank?

        identifiers, expressions = licenses_by_id

        LicenseSet.new(
          spdx_identifiers: license_ids.map { |id| identifiers[id] },
          spdx_expressions: license_ids.filter_map { |id| expressions[id] }
        )
      end

      private

      # @return [Array(Hash{Integer => String}, Hash{Integer => String})] SPDX identifiers and SPDX
      #   expressions, by license ID
      def licenses_by_id
        identifiers = {}
        expressions = {}

        ::PackageMetadata::License.select_id_and_spdx_values.each_batch(of: LICENSES_BATCH_SIZE) do |batch|
          batch.each do |license|
            if license.spdx_expression.present?
              expressions[license.id] = license.spdx_expression
            else
              identifiers[license.id] = license.spdx_identifier
            end
          end
        end

        [identifiers, expressions]
      end
      strong_memoize_attr :licenses_by_id
    end
  end
end
