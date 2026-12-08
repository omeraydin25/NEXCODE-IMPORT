# frozen_string_literal: true

module Types
  module Ci
    class PipelineScheduleVariableType < BaseObject
      graphql_name 'PipelineScheduleVariable'

      authorize :read_pipeline_schedule_variables
      authorize_granular_token permissions: :read_pipeline_schedule_variable, boundary: :project,
        boundary_type: :project

      implements VariableInterface
    end
  end
end
