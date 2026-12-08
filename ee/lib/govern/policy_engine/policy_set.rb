# frozen_string_literal: true

module Govern
  module PolicyEngine
    # The active policies GLAZ evaluates for one project and trigger, in the
    # shape Gitlab::Glaz::GovernPolicyEngine#evaluate takes as policies:.
    #
    # Read through the Policy Store interface, never Govern::Policy, so the
    # store can move to a separate service. Handing them over avoids a fetch by
    # the engine over the REST API, which was Rails calling itself.
    #
    # Group-authored policies reach a project only through its ancestor
    # chain; a policy stamped with any other namespace is left out, so it
    # never enforces outside its subtree. Organization-wide policies always
    # apply.
    class PolicySet
      TooManyPolicies = Class.new(StandardError)

      # A policy whose rules do not merge into a program. Kept apart from
      # Gitlab::PolicyStore::Error, which a store fault can raise as well.
      InvalidPolicy = Class.new(StandardError)

      EVALUATION_LIMIT = ::Gitlab::PolicyStore::Ports::PolicyRepository::MAX_PER_PAGE

      def self.for(project:, trigger:)
        new(project: project, trigger: trigger).to_a
      end

      def self.any?(project:, trigger:)
        new(project: project, trigger: trigger).any?
      end

      # @note A nil id matches the organization-wide policies.
      def self.namespace_ids(project)
        [nil, *project.group&.traversal_ids]
      end

      # @note A merge failure is raised as InvalidPolicy: the policy has no evaluable
      #   content, which the caller must not read as allow.
      def self.payload(policy)
        {
          id: policy.id,
          name: policy.name,
          version: policy.version,
          trigger_type: policy.trigger_type,
          organization_id: policy.organization_id,
          namespace_id: policy.namespace_id,
          mode: policy.mode,
          scope_rego: policy.scope_rego,
          scope_dimensions: policy.scope_dimensions,
          policy_rego: Gitlab::PolicyStore::RuleProgramMerger.new(policy.rules).merge,
          rules: policy.rules,
          actions: policy.actions,
          violation_details: policy.violation_details
        }
      rescue Gitlab::PolicyStore::Error => e
        raise InvalidPolicy, "policy #{policy.id}: #{e.message}"
      end

      def initialize(project:, trigger:)
        @project = project
        @trigger = trigger
      end

      def to_a
        page = list(per_page: EVALUATION_LIMIT)

        if page.has_next_page?
          raise TooManyPolicies,
            "more than #{EVALUATION_LIMIT} active #{trigger} policies for organization #{project.organization_id}"
        end

        page.map { |policy| self.class.payload(policy) }
      end

      def any?
        !list(per_page: 1).empty?
      end

      private

      attr_reader :project, :trigger

      def list(per_page:)
        ::Gitlab::PolicyStore.list(
          organization_id: project.organization_id,
          trigger_type: trigger,
          namespace_ids: self.class.namespace_ids(project),
          lifecycle_state: ::Gitlab::PolicyStore::Ports::PolicyRepository::DEFAULT_LIFECYCLE_STATE,
          per_page: per_page
        )
      end
    end
  end
end
