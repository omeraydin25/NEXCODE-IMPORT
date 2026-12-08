# frozen_string_literal: true

module Govern
  module PolicyEngine
    # Whether the container that holds a policy takes part in the policy store
    # experiment: the organization for an organization-wide policy, otherwise
    # the policy's top-level group.
    class PolicyOptIn
      def initialize(organization)
        @organization = organization
        @by_root_group = {}
      end

      # @param policy [Gitlab::PolicyStore::Policy]
      # @param group [Group, nil] the group that holds the policy
      def active?(policy, group)
        return organization_active? if policy.namespace_id.nil?
        return false unless group

        @by_root_group.fetch(group.traversal_ids.first) do |root_group_id|
          @by_root_group[root_group_id] = group.policy_store_experiment_active?
        end
      end

      private

      def organization_active?
        return @organization_active if defined?(@organization_active)

        @organization_active = @organization.policy_store_experiment_active?
      end
    end
  end
end
