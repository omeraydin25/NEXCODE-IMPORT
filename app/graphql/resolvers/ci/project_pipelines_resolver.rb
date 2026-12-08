# frozen_string_literal: true

# rubocop: disable Graphql/ResolverType -- The GraphQL type here gets defined in
# https://gitlab.com/gitlab-org/gitlab/blob/master/app/graphql/resolvers/concerns/resolves_pipelines.rb#L7

module Resolvers
  module Ci
    class ProjectPipelinesResolver < BaseResolver
      include LooksAhead
      include ResolvesPipelines

      authorize_granular_token permissions: :read_pipeline, boundary: :itself, boundary_type: :project

      argument :name, GraphQL::Types::String,
        required: false,
        experiment: { milestone: '19.7' },
        description: 'Filter pipelines by exact, case-sensitive name. ' \
          'Ignored when the `pipeline_name_filter` feature flag is disabled. ' \
          'Filtering by name requires permission to read builds. ' \
          'Name-filtered counts require an explicit limit between 1 and 1000.'

      alias_method :project, :object

      def resolve_with_lookahead(**args)
        args.delete(:name) if Feature.disabled?(:pipeline_name_filter, project)

        if args[:name].present?
          return ::Ci::Pipeline.none unless Ability.allowed?(current_user, :read_build, project)

          validate_name_count_limits!
        end

        apply_lookahead(resolve_pipelines(project, args))
      end

      private

      def validate_name_count_limits!
        count_limit = Types::LimitedCountableConnectionType::COUNT_LIMIT
        counts = lookahead.selections.select { |selection| selection.name == :count }
        return if counts.all? { |selection| (1..count_limit).cover?(selection.arguments[:limit]) }

        raise Gitlab::Graphql::Errors::ArgumentError,
          "Name-filtered pipeline counts require a limit between 1 and #{count_limit}."
      end

      def preloads
        {
          jobs: { statuses_order_id_desc: [:needs] },
          upstream: [:triggered_by_pipeline],
          downstream: [:triggered_pipelines],
          has_manual_actions: [:manual_actions],
          has_scheduled_actions: [:scheduled_actions],
          pipeline_schedule: [],
          name: [:pipeline_metadata],
          type: [:merge_request],
          merge_request: [{ merge_request: [:author, :target_project] }],
          merge_request_event_type: [:merge_request],
          ref_path: [:merge_request]
        }
      end
    end
  end
end
# rubocop: enable Graphql/ResolverType

Resolvers::Ci::ProjectPipelinesResolver.prepend_mod
