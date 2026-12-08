# frozen_string_literal: true

module PackageMetadata # rubocop:disable Gitlab/BoundedContexts -- Existing context, registered in https://gitlab.com/gitlab-org/gitlab/-/work_items/642128
  module Ingestion
    # The single write entry point for PMDB: workers name a dataset and hold the lease, and
    # the choice of sync service stays inside the ingestion boundary.
    #
    # Only package versions route through here. The existing datasets move onto this entry point
    # later, in phase B of https://gitlab.com/groups/gitlab-org/-/work_items/24332.
    class Sync
      UnknownDataTypeError = Class.new(ArgumentError)

      # @param data_type [String] the dataset to sync, such as 'package_versions'
      # @param lease [Gitlab::ExclusiveLease] the lease the worker holds for the run
      # @return [void]
      # @raise [UnknownDataTypeError] when the data type does not route through here
      def self.execute(data_type:, lease:)
        service_for(data_type).execute(lease: lease)

        nil
      end

      # @param data_type [String] the dataset to sync, such as 'package_versions'
      # @return [ActiveSupport::Duration]
      # @raise [UnknownDataTypeError] when the data type does not route through here
      # @note The caller's lease must last this long, because StopSignal measures elapsed time from it.
      def self.lease_timeout(data_type)
        service_for(data_type).max_lease_length
      end

      # @param data_type [String]
      # @return [Class] the dataset's V3SyncService subclass
      def self.service_for(data_type)
        case data_type
        when 'package_versions' then PackageVersionSyncService
        else raise UnknownDataTypeError, "Unknown PMDB data type: #{data_type}"
        end
      end
      private_class_method :service_for
    end
  end
end
