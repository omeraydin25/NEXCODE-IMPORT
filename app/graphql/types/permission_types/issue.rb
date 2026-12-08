# frozen_string_literal: true

module Types
  module PermissionTypes
    class Issue < BasePermissionType
      graphql_name 'IssuePermissions'
      description 'Check permissions for the current user on a issue'

      authorize_granular_token parent_authorizes: :read_issue

      abilities :read_issue, :admin_issue, :update_issue, :reopen_issue,
        :read_design, :create_design,
        :create_note, :update_design, :move_design, :move_issue, :clone_issue,
        :admin_issue_relation

      # Keeps the public destroyDesign field; the permission behind it is delete_design.
      permission_field :destroy_design

      def destroy_design
        Ability.allowed?(context[:current_user], :delete_design, object)
      end
    end
  end
end
