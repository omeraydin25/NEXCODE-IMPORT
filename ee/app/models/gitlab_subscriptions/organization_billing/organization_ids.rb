# frozen_string_literal: true

module GitlabSubscriptions
  module OrganizationBilling
    module OrganizationIds
      class << self
        # @note Looser than OrganizationBilling.active?, which also checks the nominated group and GitLab Credits:
        #   a plan tier follows the linked subscription either way.
        # @param source_organization_ids [Array<Integer>, ActiveRecord::Relation] Organization ids, or a relation
        #   that selects them
        # @return [Array<Integer>] the ids of the billing Organizations. Returns without a query while
        #   organization_billing is off for everyone, or when an Array holds only the default Organization or nil.
        def filter(source_organization_ids)
          return [] unless possibly_enabled?

          ids = source_organization_ids

          unless ids.is_a?(ActiveRecord::Relation)
            ids = Array(ids).compact.uniq.reject { |id| ::Organizations::Organization.default?(id) }
            return [] if ids.empty?
          end

          ::Organizations::Organization.without_default.id_in(ids)
            .select { |organization| ::Feature.enabled?(:organization_billing, organization) }
            .map(&:id)
        end

        # @note Reads the small link table instead of the caller's namespaces, which can be costly to expand.
        #   The join still matches each root on its own organization_id. No query runs while organization_billing
        #   was never enabled.
        # @return [Array<Integer>] the ids of the billing Organizations that are linked to a subscription
        def linked
          filter(::Organizations::OrganizationGitlabSubscription.select(:organization_id))
        end

        # @note While the flag was never enabled, callers skip the Organizations query and keep the old query shape.
        # @return [Boolean]
        def possibly_enabled?
          ::Feature.enabled?(:organization_billing, :instance) || ::Feature.persisted_name?(:organization_billing)
        end
      end
    end
  end
end
