# frozen_string_literal: true

module Types
  module Admin
    module CloudLicenses
      # rubocop: disable Graphql/AuthorizeTypes
      class LicenseHistoryEntryType < BaseObject
        graphql_name 'LicenseHistoryEntry'
        description 'Represents an entry from the Cloud License history'

        authorize_granular_token permissions: :read_license, boundary: :instance, boundary_type: :instance,
          assignable_when: [:admin]

        include ::Types::Admin::CloudLicenses::LicenseType
      end
      # rubocop: enable Graphql/AuthorizeTypes
    end
  end
end
