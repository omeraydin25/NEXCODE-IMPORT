# frozen_string_literal: true

module Types
  module WorkItems
    # rubocop:disable Graphql/AuthorizeTypes -- authorized through the parent work item widget
    class SoftwareFactoryType < BaseObject
      graphql_name 'WorkItemSoftwareFactory'
      description 'Represents the Software Factory state of a work item.'

      authorize_granular_token parent_authorizes: :read_work_item

      def self.authorization_scopes
        super + [:ai_workflows]
      end

      field :can_send, GraphQL::Types::Boolean,
        null: false,
        calls_gitaly: true,
        scopes: [:api, :read_api, :ai_workflows],
        experiment: { milestone: '19.7' },
        description: 'Indicates the current user can send the work item to the Software Factory. ' \
          'True only when a send passes all checks of `workItemSendToSoftwareFactory`, and an active ' \
          'automation has the `software_factory_enabled` rule. The checks read the triage status of ' \
          '`.gitlab-dap-factory.yml` on the default branch. An active automation must start on that status ' \
          'for the type of the work item.'

      field :in_factory, GraphQL::Types::Boolean,
        null: false,
        scopes: [:api, :read_api, :ai_workflows],
        experiment: { milestone: '19.7' },
        description: 'Indicates the work item is in the Software Factory: the work item is open, AI planning ' \
          'is enabled, and an active automation starts on its current status, or an active automation for a ' \
          'status ran on it. A work item moved back to an earlier status stays in the Software Factory.',
        method: :in_factory?

      def can_send
        object.sendable_by?(current_user)
      end
    end
    # rubocop:enable Graphql/AuthorizeTypes
  end
end
