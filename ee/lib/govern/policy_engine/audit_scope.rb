# frozen_string_literal: true

module Govern
  module PolicyEngine
    # Where a policy's audit events go: the namespace that authored it. An
    # organization has no audit scope class yet, so an organization-wide policy,
    # or one whose namespace is gone, logs at instance scope for now.
    module AuditScope
      def self.for(policy)
        (policy.namespace_id && ::Namespace.find_by_id(policy.namespace_id)) || ::Gitlab::Audit::InstanceScope.new
      end
    end
  end
end
