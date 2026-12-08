# frozen_string_literal: true

module API
  module Entities
    module Ci
      module Catalog
        class BundledComponent < Grape::Entity
          expose :server_fqdn, documentation: { type: 'String', example: 'gitlab.com' } do |component|
            component.bundled_resource.server_fqdn
          end
          expose :full_path, documentation: { type: 'String', example: 'components/sast' } do |component|
            component.bundled_resource.full_path
          end
          expose :semver, documentation: { type: 'String', example: '1.2.0' } do |component|
            component.version.semver.to_s
          end
          expose :name, documentation: { type: 'String', example: 'sast' }
          expose :file_sha256, documentation: {
            type: 'String', example: 'ed7002b439e9ac845f22357d822bac1444730fbdb6016d3ec9432297b9ec9f73'
          } do |component|
            Base64.decode64(component.file_sha256).unpack1('H*')
          end
        end
      end
    end
  end
end
