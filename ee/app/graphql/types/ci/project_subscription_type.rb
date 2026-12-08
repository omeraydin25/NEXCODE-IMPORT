# frozen_string_literal: true

module Types
  module Ci
    class ProjectSubscriptionType < BaseObject
      graphql_name 'CiProjectSubscription'

      connection_type_class Types::CountableConnectionType

      authorize :read_project_subscription
      authorize_granular_token permissions: :read_pipeline_subscription, boundaries: [
        { boundary: :upstream_project, boundary_type: :project },
        { boundary: :downstream_project, boundary_type: :project }
      ]

      field :id, Types::GlobalIDType[::Ci::Subscriptions::Project], description: "Global ID of the subscription."

      field :downstream_project, Types::Ci::Subscriptions::ProjectDetailsType,
        directives: granular_scope_directive(permissions: :read_pipeline_subscription, boundaries: [
          { boundary: :upstream_project, boundary_type: :project },
          { boundary: :downstream_project, boundary_type: :project }
        ]),
        description: "Downstream project of the subscription." \
          "When an upstream project's pipeline completes, a pipeline is triggered " \
          "in the downstream project."

      field :upstream_project, Types::Ci::Subscriptions::ProjectDetailsType,
        directives: granular_scope_directive(permissions: :read_pipeline_subscription, boundaries: [
          { boundary: :upstream_project, boundary_type: :project },
          { boundary: :downstream_project, boundary_type: :project }
        ]),
        description: "Upstream project of the subscription." \
          "When an upstream project's pipeline completes, a pipeline is triggered " \
          "in the downstream project."

      field :author, Types::UserType, description: "Author of the subscription."
    end
  end
end
