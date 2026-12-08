# frozen_string_literal: true

module Types
  module Security
    # rubocop: disable Graphql/AuthorizeTypes -- reached only through the authorized activity summary field
    class DependencyFirewallEnforcementStatusType < BaseObject
      graphql_name 'DependencyFirewallEnforcementStatus'
      description 'Whether the dependency firewall of a top-level group enforces or monitors, and since when.'
      authorize_granular_token parent_authorizes: :read_security_policy

      field :changed_by, ::Types::UserType, null: true,
        description: 'User who changed the setting. Null when it was not recorded, or the user no longer exists.'
      field :reason, ::Types::Security::DependencyFirewallMonitoringReasonEnum, null: true,
        description: 'Why the dependency firewall is monitoring. Null while enforcing, or when it was not recorded.'
      field :since, ::Types::TimeType, null: true,
        description: 'Timestamp of when the current state started. Null when it was not recorded.'
      field :state, ::Types::Security::DependencyFirewallEnforcementStateEnum, null: false,
        description: 'What the dependency firewall does for the top-level group.'

      def changed_by
        return unless object[:changed_by_id]

        ::Gitlab::Graphql::Loaders::BatchModelLoader.new(::User, object[:changed_by_id]).find
      end
    end
    # rubocop: enable Graphql/AuthorizeTypes
  end
end
