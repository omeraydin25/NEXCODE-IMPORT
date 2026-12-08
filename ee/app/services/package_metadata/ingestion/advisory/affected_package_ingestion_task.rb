# frozen_string_literal: true

module PackageMetadata
  module Ingestion
    module Advisory
      class AffectedPackageIngestionTask
        Error = Class.new(StandardError)

        def initialize(import_data, advisory_map)
          @import_data = import_data
          @advisory_map = advisory_map
        end

        def self.execute(import_data, advisory_map)
          new(import_data, advisory_map).execute
        end

        # The model's rules minus `belongs_to :advisory`, which loads the advisory per row.
        # errors_for checks pm_advisory_id is set instead, the foreign key does the rest.
        def self.validators
          @validators ||= PackageMetadata::AffectedPackage.validators.reject do |validator|
            validator.is_a?(ActiveRecord::Validations::PresenceValidator) &&
              validator.attributes.any? do |attribute|
                PackageMetadata::AffectedPackage.reflect_on_association(attribute)
              end
          end.freeze
        end

        # Same result as `valid?` without its per-record overhead, which across
        # millions of rows was slower than the rules themselves.
        def self.errors_for(affected_package)
          errors = affected_package.errors
          errors.add(:advisory, :required) if affected_package.pm_advisory_id.nil?
          validators.each { |validator| validator.validate(affected_package) }
          errors.to_hash
        end

        # validate: false because the rows were already validated above.
        # Otherwise bulk_upsert! calls `valid?` on every row again.
        #
        # @param affected_package [PackageMetadata::AffectedPackageDataObject]
        # @return [String] the package name as stored in pm_affected_packages
        def self.normalized_name(affected_package)
          ::Sbom::PackageUrl::Normalizer.normalize_name(
            type: affected_package.purl_type, text: affected_package.package_name)
        end

        def execute
          PackageMetadata::AffectedPackage.bulk_upsert!(valid_affected_packages,
            unique_by: %w[pm_advisory_id purl_type package_name distro_version], validate: false)
        end

        private

        attr_reader :import_data, :advisory_map

        def valid_affected_packages
          affected_packages.map do |affected_package|
            errors = self.class.errors_for(affected_package)

            if errors.any?
              Gitlab::ErrorTracking.track_exception(
                Error.new(
                  "invalid affected_package"),
                purl_type: affected_package.purl_type,
                package_name: affected_package.package_name,
                distro_version: affected_package.distro_version,
                errors: errors
              )

              next
            end

            affected_package
          end.reject(&:blank?)
        end

        def affected_packages
          import_data.flat_map do |data_object|
            data_object.affected_packages.map do |affected_package|
              PackageMetadata::AffectedPackage.new(
                purl_type: affected_package.purl_type,
                package_name: self.class.normalized_name(affected_package),
                solution: affected_package.solution,
                affected_range: affected_package.affected_range,
                fixed_versions: affected_package.fixed_versions,
                pm_advisory_id: advisory_map[data_object.advisory_xid]&.id,
                distro_version: affected_package.distro_version,
                versions: affected_package.versions,
                overridden_advisory_fields: affected_package.overridden_advisory_fields,
                created_at: now,
                updated_at: now
              )
            end
          end
        end

        def now
          @now ||= Time.zone.now
        end
      end
    end
  end
end
