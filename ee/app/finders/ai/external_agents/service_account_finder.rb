# frozen_string_literal: true

module Ai
  module ExternalAgents
    # Resolves the composite identity service account an external agent session mints tokens for.
    #
    # The root group names the account in its AI settings (`external_agent_service_account_id`). The account
    # is re-checked on every lookup, since it can be blocked, lose composite identity or move after it was set.
    # An account that an AI Catalog flow or a flow trigger acts as, or that ran a Duo Agent Platform workflow,
    # never resolves: an external agent must not share a flow's identity.
    class ServiceAccountFinder
      SUPPORTED_AGENT_TYPES = %w[claude-code].freeze

      def initialize(root_group:, agent_type:)
        @root_group = root_group
        @agent_type = agent_type
      end

      def execute
        return ::User.none unless root_group.is_a?(::Group) && root_group.root?
        return ::User.none unless SUPPORTED_AGENT_TYPES.include?(agent_type)

        account_id = root_group.ai_settings.external_agent_service_account_id
        return ::User.none unless account_id

        without_flow_identities(
          ::User.service_account.active
            .with_provisioning_group(root_group)
            .where(id: account_id, composite_identity_enforced: true) # rubocop:disable CodeReuse/ActiveRecord -- no scope for composite identity
        )
      end

      def service_account
        execute.first
      end

      private

      attr_reader :root_group, :agent_type

      # rubocop:disable CodeReuse/ActiveRecord -- the exclusions have no scope of their own
      def without_flow_identities(accounts)
        user_id = ::User.arel_table[:id]

        accounts
          .where_not_exists(::Ai::Catalog::ItemConsumer.where(
            ::Ai::Catalog::ItemConsumer.arel_table[:service_account_id].eq(user_id)))
          .where_not_exists(::Ai::FlowTrigger.where(::Ai::FlowTrigger.arel_table[:user_id].eq(user_id)))
          .where_not_exists(::Ai::DuoWorkflows::Workflow.where(
            ::Ai::DuoWorkflows::Workflow.arel_table[:service_account_id].eq(user_id)))
      end
      # rubocop:enable CodeReuse/ActiveRecord
    end
  end
end
