# frozen_string_literal: true

module Resolvers
  # rubocop: disable Gitlab/BoundedContexts -- this namespace is already established, embedding it deeper into another namespace would make things inconsistent.
  module PackageMetadata
    class AdvisorySyncStatusResolver < BaseResolver
      include ::PackageMetadata::AdvisoryHelpers

      # The advisory export runs every hour, so newer data is at most this old on an instance that syncs.
      RECENT_SYNC_WINDOW = 2.hours

      # GitLab exports no advisories for these package types, so an instance never has advisory data for them.
      PURL_TYPES_WITHOUT_ADVISORIES = %w[conda].freeze

      type Types::PackageMetadata::AdvisorySyncStatusType, null: true

      authorize_granular_token permissions: :read_metadata, boundary: :instance, boundary_type: :instance

      def resolve
        return unless current_user_allowed?(current_user)

        purl_types = purl_type_syncs
        newest = purl_types.filter_map { |sync| sync[:last_synced_at] unless sync[:status] == 'disabled' }.max

        {
          synced_recently: newest.present? && newest >= RECENT_SYNC_WINDOW.ago,
          purl_types: purl_types
        }
      end

      private

      def purl_type_syncs
        synced = ::PackageMetadata::API.advisory_sync_status
        enabled = enabled_purl_types

        advisory_purl_types.map do |purl_type|
          last_synced_at = synced[purl_type]&.then { |sequence| Time.zone.at(sequence) }

          {
            purl_type: purl_type,
            status: status(enabled.include?(purl_type), last_synced_at),
            last_synced_at: last_synced_at
          }
        end
      end

      def status(enabled, last_synced_at)
        return 'disabled' unless enabled

        last_synced_at ? 'ready' : 'syncing'
      end

      def advisory_purl_types
        (::Enums::Sbom.purl_types.keys - ::Enums::Sbom::INTERNAL_PURL_TYPES - PURL_TYPES_WITHOUT_ADVISORIES).sort
      end

      def enabled_purl_types
        Gitlab::CurrentSettings.current_application_settings.package_metadata_purl_types_names.map(&:to_s)
      end
    end
  end
  # rubocop: enable Gitlab/BoundedContexts
end
