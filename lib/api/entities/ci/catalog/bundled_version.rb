# frozen_string_literal: true

module API
  module Entities
    module Ci
      module Catalog
        class BundledVersion < Grape::Entity
          expose :server_fqdn, documentation: { type: 'String', example: 'gitlab.com' } do |version|
            version.bundled_resource.server_fqdn
          end
          expose :full_path, documentation: { type: 'String', example: 'components/sast' } do |version|
            version.bundled_resource.full_path
          end
          expose :name, documentation: { type: 'String', example: 'SAST' } do |version|
            version.bundled_resource.name
          end
          expose :description, documentation: { type: 'String', example: 'Static analysis' } do |version|
            version.bundled_resource.description
          end
          expose :semver, documentation: { type: 'String', example: '1.2.0' } do |version|
            version.semver.to_s
          end
          expose :released_at, documentation: { type: 'DateTime', example: '2026-11-18T12:00:00Z' }
          expose :readme, documentation: { type: 'String', example: '# SAST' }
        end
      end
    end
  end
end
