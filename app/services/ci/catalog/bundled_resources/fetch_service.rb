# frozen_string_literal: true

module Ci
  module Catalog
    module BundledResources
      class FetchService
        def initialize(server_fqdn:, full_path:, semver:, name:)
          @server_fqdn = server_fqdn
          @full_path = full_path
          @semver = semver
          @name = name
        end

        def execute
          version_result = VersionFetchService.new(server_fqdn: server_fqdn, full_path: full_path, semver: semver)
            .execute
          return not_found if version_result.error?

          component = version_result.payload[:version].find_component(name)
          return not_found unless component&.file_sha256

          ServiceResponse.success(
            payload: version_result.payload.merge(component: component, content: component.file.read)
          )
        end

        private

        attr_reader :server_fqdn, :full_path, :semver, :name

        def not_found
          ServiceResponse.error(message: 'Bundled component not found', reason: :not_found)
        end
      end
    end
  end
end
