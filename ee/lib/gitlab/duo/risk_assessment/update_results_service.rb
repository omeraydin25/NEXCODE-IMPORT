# frozen_string_literal: true

module Gitlab
  module Duo
    module RiskAssessment
      # Accepts the per-area results of the risk assessment flow. Nothing is stored yet.
      class UpdateResultsService
        def initialize(merge_request:, workflow:, diff_sha:, areas:)
          @merge_request = merge_request
          @workflow = workflow
          @diff_sha = diff_sha
          @areas = areas
        end

        def execute
          ServiceResponse.success
        end
      end
    end
  end
end
