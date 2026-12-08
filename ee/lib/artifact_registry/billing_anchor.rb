# frozen_string_literal: true

module ArtifactRegistry
  # The top-level group Artifact Registry bills for an organization. Activation and the trial must
  # agree on it, or trial credits land on a namespace AR does not bill. The organization needs
  # exactly one until https://gitlab.com/groups/gitlab-org/-/work_items/23686 lets an owner nominate it.
  module BillingAnchor
    def self.resolve(organization)
      top_level_groups = TopLevelGroups.first_two(organization)

      case top_level_groups.length
      when 0
        ServiceResponse.error(
          message: s_('ArtifactRegistry|Organization has no top-level groups.'),
          reason: :no_billing_anchor
        )
      when 1
        ServiceResponse.success(payload: { group: top_level_groups.first })
      else
        ServiceResponse.error(
          message: s_('ArtifactRegistry|Organization has more than one top-level group.'),
          reason: :multiple_billing_anchors
        )
      end
    end
  end
end
