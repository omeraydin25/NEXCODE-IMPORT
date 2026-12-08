# frozen_string_literal: true

module Types
  module Analytics
    module CycleAnalytics
      module FlowMetrics
        def self.[](context = :project)
          Class.new(BaseObject) do
            graphql_name "#{context.capitalize}ValueStreamAnalyticsFlowMetrics"
            description 'Exposes aggregated value stream flow metrics'

            # Project.flowMetrics resolves to the project namespace.
            if context == :group
              authorize_granular_token permissions: :read_cycle_analytics, boundary: :itself, boundary_type: :group
            else
              authorize_granular_token permissions: :read_cycle_analytics, boundary: :project, boundary_type: :project
            end

            field :issue_count,
              Types::Analytics::CycleAnalytics::MetricType,
              null: true,
              description: 'Number of issues opened in the given period.',
              resolver: Resolvers::Analytics::CycleAnalytics::IssueCountResolver[context]
            field :deployment_count,
              Types::Analytics::CycleAnalytics::MetricType,
              null: true,
              description: 'Number of production deployments in the given period.',
              resolver: Resolvers::Analytics::CycleAnalytics::DeploymentCountResolver[context]
          end
        end
      end
    end
  end
end

mod = Types::Analytics::CycleAnalytics::FlowMetrics
mod.prepend_mod_with('Types::Analytics::CycleAnalytics::FlowMetrics')
