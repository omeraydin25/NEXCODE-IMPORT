# frozen_string_literal: true

module Types
  module Ml
    # rubocop: disable Graphql/AuthorizeTypes -- authorization in ModelDetailsResolver
    class CandidateType < ::Types::BaseObject
      graphql_name 'MlCandidate'
      description 'Candidate for a model version in the model registry'

      CALL_LIMIT_DESCRIPTION = 'When the `limit_ml_candidate_graphql_fields` feature flag is enabled for the ' \
        "candidate's project, this field can only be resolved for one candidate per operation."

      LATEST_METRICS_PAGE_SIZE = 50

      authorize_granular_token permissions: :read_ml_flow_run, boundary: :project, boundary_type: :project

      connection_type_class Types::LimitedCountableConnectionType

      present_using ::Ml::CandidatePresenter

      field :id, ::Types::GlobalIDType[::Ml::Candidate], null: false, description: 'ID of the candidate.'

      field :name, ::GraphQL::Types::String,
        null: true,
        description: 'Name of the candidate.'

      field :iid, ::GraphQL::Types::Int,
        null: false,
        description: 'IID of the candidate scoped to project.'

      field :eid, ::GraphQL::Types::String,
        null: false,
        description: 'MLflow uuid for the candidate.'

      field :status, ::GraphQL::Types::String,
        null: true,
        description: 'Candidate status.'

      field :created_at, Types::TimeType, null: false, description: 'Date of creation.'

      field :params, ::Types::Ml::CandidateParamType.connection_type,
        null: false,
        description: "Parameters for the candidate. #{CALL_LIMIT_DESCRIPTION}",
        directives: granular_scope_directive(permissions: :read_ml_flow_run, boundary: :project,
          boundary_type: :project) do
        extension ::Gitlab::Graphql::Limit::MlCandidateFieldCallCount, limit: 1
      end

      field :metrics, ::Types::Ml::CandidateMetricType.connection_type,
        null: false,
        description: "Metrics for the candidate. #{CALL_LIMIT_DESCRIPTION}",
        resolver: ::Resolvers::Ml::CandidateMetricsResolver,
        directives: granular_scope_directive(permissions: :read_ml_flow_run, boundary: :project,
          boundary_type: :project) do
        extension ::Gitlab::Graphql::Limit::MlCandidateFieldCallCount, limit: 1
      end

      field :latest_metrics, ::Types::Ml::CandidateLatestMetricType.connection_type,
        null: false,
        experiment: { milestone: '19.7' },
        max_page_size: LATEST_METRICS_PAGE_SIZE,
        description: "Latest value of each metric of the candidate, ordered by metric name. " \
          "Returns at most #{LATEST_METRICS_PAGE_SIZE} metrics per page. " \
          'This field can only be resolved for one candidate per operation. ' \
          'Returns no metrics if the `ml_candidate_metrics_pagination` feature flag is disabled.',
        resolver: ::Resolvers::Ml::CandidateLatestMetricsResolver,
        connection_extension: ::Gitlab::Graphql::Extensions::ForwardOnlyExternallyPaginatedArrayExtension do
        extension ::Gitlab::Graphql::Limit::FieldCallCount, limit: 1
      end

      field :metadata, ::Types::Ml::CandidateMetadataType.connection_type,
        null: false,
        description: "Metadata entries for the candidate. #{CALL_LIMIT_DESCRIPTION}",
        directives: granular_scope_directive(permissions: :read_ml_flow_run, boundary: :project,
          boundary_type: :project) do
        extension ::Gitlab::Graphql::Limit::MlCandidateFieldCallCount, limit: 1
      end

      field :ci_job, ::Types::Ci::JobType,
        null: true,
        description: 'CI information about the job that created the candidate.'

      field :creator, ::Types::UserType,
        null: true,
        description: 'User that created the candidate.'

      field :_links, ::Types::Ml::CandidateLinksType, null: false, method: :itself,
        description: 'Map of links to perform actions on the candidate.',
        directives: granular_scope_directive(permissions: :read_ml_flow_run, boundary: :project,
          boundary_type: :project)

      def ci_job
        return unless object.from_ci? && Ability.allowed?(current_user, :read_build, object.ci_build)

        object.ci_build
      end
    end
    # rubocop: enable Graphql/AuthorizeTypes
  end
end
