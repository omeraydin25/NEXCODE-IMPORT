# frozen_string_literal: true

module Types
  module MergeRequests
    module RiskAssessment
      # rubocop:disable Graphql/AuthorizeTypes -- authorized through the merge request that owns the assessment
      class CriteriaFileType < BaseObject
        graphql_name 'MergeRequestRiskCriteriaFile'
        description 'Criteria file that a merge request risk assessment used.'

        authorize_granular_token skip_reason: :parent_authorizes

        def self.authorization_scopes
          super + [:ai_workflows]
        end

        field :layer, CriteriaLayerEnum,
          null: false,
          scopes: [:api, :read_api, :ai_workflows],
          description: 'Layer of the criteria file.'

        field :commit_sha, GraphQL::Types::String,
          null: false,
          scopes: [:api, :read_api, :ai_workflows],
          description: 'Commit of the criteria file that the assessment used.'

        field :web_path, GraphQL::Types::String,
          null: true,
          scopes: [:api, :read_api, :ai_workflows],
          description: 'Web path of the criteria file at the commit that the assessment used.'
      end
      # rubocop:enable Graphql/AuthorizeTypes
    end
  end
end
