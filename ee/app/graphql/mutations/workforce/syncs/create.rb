# frozen_string_literal: true

module Mutations
  module Workforce
    module Syncs
      class Create < BaseMutation
        graphql_name 'WorkforceSyncCreate'
        description 'Starts a sync of the workforce hierarchy of a group from its Workday integration. ' \
          'A sync that is already queued or running runs once more after it finishes. ' \
          'Available only on GitLab.com, and only if the `workday_integration` feature flag is enabled. ' \
          'Ultimate only.'

        include Mutations::ResolvesGroup

        authorize :create_workforce_sync
        authorize_granular_token permissions: :create_workforce_sync,
          boundary_argument: :group_path, boundary_type: :group

        argument :group_path, GraphQL::Types::ID,
          required: true,
          description: 'Full path of the top-level group to sync.'

        def resolve(group_path:)
          group = authorized_find!(group_path: group_path)
          # An unsaved integration gets the service's "not available" error, like an inactive one.
          integration = ::Integrations::Workday.find_for_group(group) || ::Integrations::Workday.new(group: group)

          { errors: ::Workforce::Sync::TriggerService.new(integration).execute.errors }
        end

        private

        def find_object(group_path:)
          resolve_group(full_path: group_path)
        end
      end
    end
  end
end
