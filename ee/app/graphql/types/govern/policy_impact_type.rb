# frozen_string_literal: true

module Types
  module Govern
    # rubocop:disable Graphql/AuthorizeTypes -- Only reachable through the impact field, which
    # authorizes read_govern_policy on the parent container (group or organization).
    class PolicyImpactType < BaseObject
      graphql_name 'GovernPolicyImpact'
      description 'Projects in the scope of an unsaved policy that violate its rules today, ' \
        'as the first scheduled check after saving the policy would find them.'

      authorize_granular_token skip_reason: :parent_authorizes

      MAX_PROJECTS = ::Govern::PolicyEngine::Impact::Analysis::MAX_PROJECTS
      MAX_LISTED_PROJECTS = ::Govern::PolicyEngine::Impact::Analysis::MAX_LISTED_PROJECTS

      field :projects_in_scope_count, GraphQL::Types::Int,
        null: false,
        experiment: { milestone: '19.7' },
        description: 'Number of projects in the scope of the policy that were checked. ' \
          "At most #{MAX_PROJECTS}. `complete` is false when the scope holds more."

      field :violating_count, GraphQL::Types::Int,
        null: false,
        experiment: { milestone: '19.7' },
        description: 'Number of checked projects that violate the policy.'

      field :compliant_count, GraphQL::Types::Int,
        null: false,
        experiment: { milestone: '19.7' },
        description: 'Number of checked projects that comply with the policy.'

      field :complete, GraphQL::Types::Boolean,
        null: false,
        experiment: { milestone: '19.7' },
        description: 'Indicates every project in the scope was checked. False when the project cap ' \
          'or the time budget stopped the check, or when the analysis is unavailable for the policy.'

      field :unavailable_reason, ::Types::Govern::PolicyImpactUnavailableReasonEnum,
        null: true,
        experiment: { milestone: '19.7' },
        description: 'Reason the analysis is unavailable for the policy, such as a custom rule ' \
          'or a custom scope. Null when the check ran.'

      # rubocop:disable GraphQL/ExtractType -- violatingCount counts every violating project while
      # violatingProjects is a capped sample; nesting them would present the sample as the whole.
      field :violating_projects, [::Types::Govern::PolicyImpactProjectType],
        null: false,
        experiment: { milestone: '19.7' },
        description: "First #{MAX_LISTED_PROJECTS} violating projects, in ID order. " \
          '`violatingCount` gives the total.'
      # rubocop:enable GraphQL/ExtractType
    end
    # rubocop:enable Graphql/AuthorizeTypes
  end
end
