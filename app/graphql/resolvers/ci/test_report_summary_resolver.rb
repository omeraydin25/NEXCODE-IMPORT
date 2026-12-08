# frozen_string_literal: true

module Resolvers
  module Ci
    class TestReportSummaryResolver < BaseResolver
      type ::Types::Ci::TestReportSummaryType, null: true

      authorize_granular_token permissions: :read_pipeline_test_report_summary, boundary: :project,
        boundary_type: :project

      alias_method :pipeline, :object

      def resolve(**args)
        TestReportSummarySerializer
          .new(project: pipeline.project, current_user: current_user)
          .represent(pipeline.accessible_test_report_summary(current_user))
      end
    end
  end
end
