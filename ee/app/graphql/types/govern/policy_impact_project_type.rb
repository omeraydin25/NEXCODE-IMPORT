# frozen_string_literal: true

module Types
  module Govern
    # rubocop:disable Graphql/AuthorizeTypes -- Only reachable through the impact field, which
    # authorizes read_govern_policy on the container; whoever manages its policies manages its projects.
    class PolicyImpactProjectType < BaseObject
      graphql_name 'GovernPolicyImpactProject'
      description 'Project an unsaved policy finds in violation.'

      authorize_granular_token skip_reason: :parent_authorizes

      field :id, ::Types::GlobalIDType[::Project],
        null: false,
        experiment: { milestone: '19.7' },
        description: 'Global ID of the project.'

      field :name, GraphQL::Types::String,
        null: false,
        experiment: { milestone: '19.7' },
        description: 'Name of the project.'

      field :full_path, GraphQL::Types::ID,
        null: false,
        experiment: { milestone: '19.7' },
        description: 'Full path of the project.'

      # rubocop:disable GraphQL/ExtractType -- mirrors Types::ProjectType, which exposes both; the frontend
      # links with paths, not URLs (local-rules/vue-no-web-url).
      field :web_url, GraphQL::Types::String,
        null: false,
        experiment: { milestone: '19.7' },
        description: 'Web URL of the project.'

      field :web_path, GraphQL::Types::String,
        null: false,
        experiment: { milestone: '19.7' },
        description: 'Web path of the project.'
      # rubocop:enable GraphQL/ExtractType

      def web_path
        ::Gitlab::Routing.url_helpers.project_path(object)
      end
    end
    # rubocop:enable Graphql/AuthorizeTypes
  end
end
