# frozen_string_literal: true

module Authz
  module OauthApplicationGranularScopes
    # Deletes the granular scopes that group-owned applications declare on groups and projects
    # outside their owning group, along with the copies in those applications' consent grants.
    # Tokens read the grant on every request, so they lose that access without being revoked.
    class PruneOutsideOwnerService
      GRANT_BATCH_SIZE = 100

      # @param root_namespace_id [Integer] the top-level group whose applications to check
      def initialize(root_namespace_id:)
        @root_namespace_id = root_namespace_id
      end

      def execute
        root = ::Group.find_by_id(root_namespace_id)
        return unless root

        ::Authn::OauthApplication.owned_by_namespaces(root.self_and_descendant_ids).find_each do |application|
          prune(application)
        end
      end

      private

      attr_reader :root_namespace_id

      def prune(application)
        return unless application.includes_scope?(::Gitlab::Auth::GRANULAR_SCOPE.to_s)

        # Only groups of the hierarchy are queried, so the owner is always a group
        owner = application.owner
        outside = rows_outside(application, GranularScopes::GroupBoundaryRule.new(owner))
        OauthApplicationGranularScope.id_in(outside.map(&:id)).delete_all if outside.any?

        # After the declared rows, so a consent saved meanwhile is caught too. It checks each copy
        # against the owner, so a retry still finds the copies a failed run left behind.
        prune_grants(application, owner)

        # Last, since the marker is what brings a retry back to the grant pass
        application.oauth_application_granular_scopes.reset
        application.save! unless application.granular?
      end

      def rows_outside(application, rule)
        application.oauth_application_granular_scopes.with_granular_scope_namespace.reject do |row|
          namespace = row.granular_scope.namespace
          namespace.nil? || rule.allowed_namespace?(namespace)
        end
      end

      def prune_grants(application, owner)
        application.oauth_consent_grants.each_batch(of: GRANT_BATCH_SIZE) do |grants|
          OauthConsentGrantGranularScope.for_grants_outside_group(grants, owner).delete_all
        end
      end
    end
  end
end
