# frozen_string_literal: true

module Types
  module PermissionTypes
    class Epic < BasePermissionType
      graphql_name 'EpicPermissions'
      description 'Check permissions for the current user on an epic'

      authorize_granular_token parent_authorizes: :read_epic

      abilities :read_epic, :read_epic_iid, :update_epic, :admin_epic,
        :create_epic, :create_note, :award_emoji, :admin_epic_relation

      # Keeps the public destroyEpic field; the permission behind it is delete_epic.
      permission_field :destroy_epic, resolver_method: :can_delete_epic?

      def can_delete_epic?
        Ability.allowed?(context[:current_user], :delete_epic, object)
      end
    end
  end
end
