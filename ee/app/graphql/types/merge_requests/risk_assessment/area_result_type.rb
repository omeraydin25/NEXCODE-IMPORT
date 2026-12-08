# frozen_string_literal: true

module Types
  module MergeRequests
    module RiskAssessment
      # rubocop:disable Graphql/AuthorizeTypes -- authorized through the merge request that owns the assessment
      class AreaResultType < BaseObject
        graphql_name 'MergeRequestRiskAreaResult'
        description 'Merge request risk assessment result for an area.'

        authorize_granular_token skip_reason: :parent_authorizes

        def self.authorization_scopes
          super + [:ai_workflows]
        end

        field :name, GraphQL::Types::String,
          null: false,
          scopes: [:api, :read_api, :ai_workflows],
          description: 'Name of the area.'

        field :layer, CriteriaLayerEnum,
          null: false,
          scopes: [:api, :read_api, :ai_workflows],
          description: 'Layer of the criteria file that defines the area.'

        field :status, AreaResultStatusEnum,
          null: false,
          scopes: [:api, :read_api, :ai_workflows],
          description: 'Whether the area was assessed or skipped.'

        field :risk_level, RiskLevelEnum,
          null: true,
          scopes: [:api, :read_api, :ai_workflows],
          description: 'Final risk level of the area after the minimum risk level is applied. ' \
            'Null when the area was skipped.'

        field :assessed_risk_level, RiskLevelEnum,
          null: true,
          scopes: [:api, :read_api, :ai_workflows],
          description: 'Assessed risk level of the area before the minimum risk level is applied. ' \
            'Null when the assessment gave no valid level.'

        field :minimum_level, RiskLevelEnum,
          null: true,
          scopes: [:api, :read_api, :ai_workflows],
          description: 'Minimum risk level set in the area definition.'

        field :files_count, GraphQL::Types::Int,
          null: true,
          scopes: [:api, :read_api, :ai_workflows],
          description: 'Number of changed files that the area definition matched.'

        field :reason, GraphQL::Types::String,
          null: true,
          scopes: [:api, :read_api, :ai_workflows],
          description: 'Reason for the risk level, or why the area was skipped.'
      end
      # rubocop:enable Graphql/AuthorizeTypes
    end
  end
end
