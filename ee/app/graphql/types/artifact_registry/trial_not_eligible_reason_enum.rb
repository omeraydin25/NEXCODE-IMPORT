# frozen_string_literal: true

module Types
  module ArtifactRegistry
    class TrialNotEligibleReasonEnum < BaseEnum
      graphql_name 'ArtifactRegistryTrialNotEligibleReason'
      description 'Reason an organization cannot start an Artifact Registry trial.'

      value 'NO_TOP_LEVEL_GROUP', value: :no_billing_anchor,
        description: 'Organization has no top-level group to bill the trial to.',
        experiment: { milestone: '19.7' }
      value 'MULTIPLE_TOP_LEVEL_GROUPS', value: :multiple_billing_anchors,
        description: 'Organization has more than one top-level group, so the group to bill is unknown.',
        experiment: { milestone: '19.7' }
      value 'NOT_OFFERED', value: :not_offered,
        description: 'CustomersDot does not offer a trial, for example because the subscription already used one.',
        experiment: { milestone: '19.7' }
    end
  end
end
