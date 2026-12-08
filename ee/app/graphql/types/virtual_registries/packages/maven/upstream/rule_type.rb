# frozen_string_literal: true

module Types
  module VirtualRegistries
    module Packages
      module Maven
        module Upstream
          class RuleType < ::Types::BaseObject
            graphql_name 'MavenUpstreamRule'
            description 'Represents a Maven upstream rule.'

            authorize :read_virtual_registry
            authorize_granular_token permissions: :read_maven_virtual_registry_upstream, boundary: :group,
              boundary_type: :group

            implements ::Types::VirtualRegistries::Upstream::RuleInterface
          end
        end
      end
    end
  end
end
