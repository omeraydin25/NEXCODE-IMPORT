# frozen_string_literal: true

module Analytics
  module AggregationEngines
    module Support
      # Keeps rows whose environment has one of the given tiers. Tables such as
      # `siphon_dora_daily_metrics` only store `environment_id`, so the tier is read
      # from the latest version of each `siphon_environments` row.
      class EnvironmentTierFilter < ::Gitlab::Analytics::Aggregation::ClickHouse::FilterDefinition
        ENVIRONMENTS_TABLE = 'siphon_environments'

        def validate_part(part)
          super
          return if part.errors.any?

          sources = part.query_plan.engine.context[:authorization_resources]
          if sources.blank?
            raise ArgumentError, "`authorization_resources:` is required in the engine context " \
              "to filter by `#{identifier}`"
          end

          # Scopes the environments subquery to the request's sources, so it doesn't scan every environment.
          part.configuration[:traversal_paths] = Array.wrap(sources).map { |source| traversal_path_for(source) }
        end

        private

        def apply(query_builder, filter_config)
          environment_ids = environment_ids_query(filter_config[:values], filter_config.fetch(:traversal_paths))

          query_builder.where(query_builder[:environment_id].in(environment_ids.to_arel))
        end

        def environment_ids_query(tiers, traversal_paths)
          environments = ::ClickHouse::Client::QueryBuilder.new(ENVIRONMENTS_TABLE)
          version = environments[:_siphon_replicated_at]

          in_scope = traversal_paths.map do |path|
            environments.func('startsWith', [environments[:traversal_path], environments.quote(path)])
          end.reduce(:or)

          # argMax skips NULL, so the tier goes through tuple() to keep a NULL latest value.
          latest_tier = environments.func('tupleElement', [
            environments.func('argMax', [environments.func('tuple', [environments[:tier]]), version]),
            Arel.sql('1')
          ])

          environments
            .select(environments[:id])
            .where(in_scope)
            .group(environments[:id])
            .having(environments.func('argMax', [environments[:_siphon_deleted], version]).eq(0))
            .having(latest_tier.in(tiers))
        end

        def traversal_path_for(source)
          namespace = source.is_a?(::Project) ? source.project_namespace : source

          namespace.traversal_path(with_organization: true)
        end
      end
    end
  end
end
