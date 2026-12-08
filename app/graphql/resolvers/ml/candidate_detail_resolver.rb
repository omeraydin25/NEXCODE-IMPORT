# frozen_string_literal: true

module Resolvers
  module Ml
    class CandidateDetailResolver < Resolvers::BaseResolver
      extension ::Gitlab::Graphql::Limit::FieldCallCount, limit: 1

      type ::Types::Ml::CandidateType, null: true

      argument :id, ::Types::GlobalIDType[::Ml::Candidate],
        required: true,
        description: 'ID of the candidate.'

      def resolve(id:)
        Gitlab::Graphql::Lazy.with_value(GitlabSchema.find_by_gid(id)) do |candidate|
          next if candidate.nil? || candidate.experiment.deleted_on?
          next unless Feature.enabled?(:ml_candidate_metrics_pagination, candidate.project)

          candidate if Ability.allowed?(current_user, :read_model_experiments, candidate.project)
        end
      end
    end
  end
end
