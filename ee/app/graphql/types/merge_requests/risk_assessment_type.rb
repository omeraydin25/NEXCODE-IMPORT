# frozen_string_literal: true

module Types
  module MergeRequests
    # rubocop:disable Graphql/AuthorizeTypes -- authorized through the merge request that owns the assessment
    class RiskAssessmentType < BaseObject
      graphql_name 'MergeRequestRiskAssessment'
      description 'Risk assessment for a merge request.'

      authorize_granular_token skip_reason: :parent_authorizes

      def self.authorization_scopes
        super + [:ai_workflows]
      end

      field :id, ::Types::GlobalIDType,
        null: false,
        scopes: [:api, :read_api, :ai_workflows],
        description: 'ID of the assessment.'

      field :status, ::Types::MergeRequests::RiskAssessment::StatusEnum,
        null: false,
        scopes: [:api, :read_api, :ai_workflows],
        description: 'Status of the assessment.'

      field :risk_level, ::Types::MergeRequests::RiskAssessment::RiskLevelEnum,
        null: true,
        scopes: [:api, :read_api, :ai_workflows],
        description: 'Highest risk level of the assessed areas. Null until the assessment completes.'

      field :area_results, [::Types::MergeRequests::RiskAssessment::AreaResultType],
        null: false,
        scopes: [:api, :read_api, :ai_workflows],
        description: 'Assessed and skipped areas that the merge request touches. ' \
          'This field can only be resolved once per request.' do
        extension ::Gitlab::Graphql::Limit::FieldCallCount, limit: 1
      end

      field :criteria_files, [::Types::MergeRequests::RiskAssessment::CriteriaFileType],
        null: false,
        scopes: [:api, :read_api, :ai_workflows],
        description: 'Criteria files that the assessment used, one for each layer.'

      field :changed_files_count, GraphQL::Types::Int,
        null: true,
        scopes: [:api, :read_api, :ai_workflows],
        description: 'Number of files that the merge request changes.'

      field :assessed_files_count, GraphQL::Types::Int,
        null: true,
        scopes: [:api, :read_api, :ai_workflows],
        description: 'Number of changed files that at least one area definition matched.'

      field :head_sha, GraphQL::Types::String,
        null: false,
        scopes: [:api, :read_api, :ai_workflows],
        description: 'Head commit of the merge request when the assessment ran.'

      field :stale, GraphQL::Types::Boolean,
        null: false,
        scopes: [:api, :read_api, :ai_workflows],
        description: 'Whether the changes in the merge request differ from the ones that were assessed. ' \
          'A rebase that keeps the same changes does not make the assessment stale.'

      field :created_at, ::Types::TimeType,
        null: false,
        scopes: [:api, :read_api, :ai_workflows],
        description: 'When the assessment started.'

      field :completed_at, ::Types::TimeType,
        null: true,
        scopes: [:api, :read_api, :ai_workflows],
        description: 'When the assessment completed.'

      field :duo_workflow_id, GraphQL::Types::Int,
        null: true,
        scopes: [:api, :read_api, :ai_workflows],
        description: 'ID of the GitLab Duo workflow session that produced the assessment.'
    end
    # rubocop:enable Graphql/AuthorizeTypes
  end
end
