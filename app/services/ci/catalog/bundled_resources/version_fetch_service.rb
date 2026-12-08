# frozen_string_literal: true

module Ci
  module Catalog
    module BundledResources
      class VersionFetchService
        def initialize(server_fqdn:, full_path:, semver:)
          @server_fqdn = server_fqdn
          @full_path = full_path
          @semver = semver
        end

        def execute
          return not_found unless server_fqdn.to_s.casecmp?(::Gitlab.config.gitlab.server_fqdn)

          version = ::Ci::Catalog::BundledResource.find_bundled_version(
            server_fqdn: server_fqdn, full_path: full_path, semver: semver
          )
          return not_found unless version

          project = ::Project.find_by_full_path(version.bundled_resource.full_path)
          return not_found unless Eligibility.eligible?(project)

          ServiceResponse.success(payload: { bundled_resource: version.bundled_resource, version: version })
        end

        private

        attr_reader :server_fqdn, :full_path, :semver

        def not_found
          ServiceResponse.error(message: 'Bundled version not found', reason: :not_found)
        end
      end
    end
  end
end
