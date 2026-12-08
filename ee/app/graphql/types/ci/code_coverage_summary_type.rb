# frozen_string_literal: true

module Types
  module Ci
    # rubocop: disable Graphql/AuthorizeTypes
    class CodeCoverageSummaryType < BaseObject
      graphql_name 'CodeCoverageSummary'
      description 'Represents the code coverage summary for a project'

      # Code coverage is pipeline data, so a fine-grained token reads it with read_pipeline,
      # the permission Types::Ci::PipelineType already requires, not read_project.
      authorize_granular_token parent_authorizes: :read_pipeline

      field :average_coverage,
        GraphQL::Types::Float,
        null: true,
        description: 'Average percentage of the different code coverage results available for the project.'

      field :coverage_count,
        GraphQL::Types::Int,
        null: true,
        description: 'Number of different code coverage results available.'

      field :last_updated_on,
        Types::DateType,
        null: true,
        description: 'Latest date when the code coverage was created for the project.'
    end
    # rubocop: enable Graphql/AuthorizeTypes
  end
end
