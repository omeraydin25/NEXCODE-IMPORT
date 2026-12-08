# frozen_string_literal: true

module Types
  module PermissionTypes
    module Ci
      class Pipeline < BasePermissionType
        graphql_name 'PipelinePermissions'

        authorize_granular_token parent_authorizes: :read_pipeline

        abilities :admin_pipeline
        ability_field :update_pipeline, calls_gitaly: true
        ability_field :cancel_pipeline, calls_gitaly: true

        # Keeps the public destroyPipeline field; the permission behind it is delete_pipeline.
        permission_field :destroy_pipeline, resolver_method: :can_delete_pipeline?

        def can_delete_pipeline?
          Ability.allowed?(context[:current_user], :delete_pipeline, object)
        end
      end
    end
  end
end
